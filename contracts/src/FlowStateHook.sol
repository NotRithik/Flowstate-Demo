// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {BaseHook} from "v4-periphery/utils/BaseHook.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/interfaces/callback/IUnlockCallback.sol";
import {Hooks} from "v4-core/libraries/Hooks.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency, CurrencyLibrary} from "v4-core/types/Currency.sol";
import {
    BeforeSwapDelta,
    BeforeSwapDeltaLibrary
} from "v4-core/types/BeforeSwapDelta.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {
    ModifyLiquidityParams,
    SwapParams
} from "v4-core/types/PoolOperation.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {
    TransientStateLibrary
} from "v4-core/libraries/TransientStateLibrary.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {
    SafeERC20
} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";

import {ISablierFlowMin} from "./interfaces/ISablierFlowMin.sol";

/// @title FlowStateHook
/// @notice Uniswap v4 Hook for trustless DCA execution from Sablier Flow streams
/// @dev Enables pre-signed intents to be executed within specified block windows
contract FlowStateHook is BaseHook, IUnlockCallback {
    using SafeERC20 for IERC20;
    using CurrencyLibrary for Currency;

    /*//////////////////////////////////////////////////////////////////////////
                                    ERRORS
    //////////////////////////////////////////////////////////////////////////*/

    error TooEarly();
    error TooLate();
    error InvalidSignature();
    error AlreadyExecuted();
    error InsufficientFee();
    error NotStreamRecipient();
    error NotApproved();
    error StreamNotActive();
    error ZeroAmount();

    /*//////////////////////////////////////////////////////////////////////////
                                    EVENTS
    //////////////////////////////////////////////////////////////////////////*/

    event StrategyExecuted(
        address indexed user,
        uint256 indexed streamId,
        uint128 amount,
        bool isSwap,
        bytes32 intentHash
    );

    /*//////////////////////////////////////////////////////////////////////////
                                STATE VARIABLES
    //////////////////////////////////////////////////////////////////////////*/

    /// @notice Sablier Flow contract
    ISablierFlowMin public immutable sablierFlow;

    /// @notice EIP-712 domain separator typehash
    bytes32 public constant DOMAIN_SEPARATOR_TYPEHASH =
        keccak256(
            "EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"
        );

    /// @notice EIP-712 intent typehash
    bytes32 public constant INTENT_TYPEHASH =
        keccak256(
            "Intent(address user,uint256 streamId,uint128 amount,uint256 minBlock,uint256 maxBlock,uint256 nonce,bool isSwap,bytes32 poolKeyHash)"
        );

    /// @notice Replay protection for executed intents
    mapping(bytes32 => bool) public executedIntents;

    /*//////////////////////////////////////////////////////////////////////////
                                    STRUCTS
    //////////////////////////////////////////////////////////////////////////*/

    /// @notice Intent structure for pre-signed DCA execution
    /// @param user The stream recipient who signed this intent
    /// @param streamId The Sablier Flow stream ID to withdraw from
    /// @param amount Amount to withdraw (0 = withdrawMax)
    /// @param minBlock Earliest block number for execution
    /// @param maxBlock Latest block number for execution
    /// @param nonce Unique nonce for replay protection
    /// @param isSwap True for swap, false for add liquidity
    /// @param targetPool The Uniswap v4 pool to interact with
    struct Intent {
        address user;
        uint256 streamId;
        uint128 amount;
        uint256 minBlock;
        uint256 maxBlock;
        uint256 nonce;
        bool isSwap;
        PoolKey targetPool;
    }

    /// @notice Callback data for pool manager unlock
    struct CallbackData {
        PoolKey key;
        uint128 amount;
        bool isSwap;
        address sender;
        bytes hookData;
    }

    /*//////////////////////////////////////////////////////////////////////////
                                  CONSTRUCTOR
    //////////////////////////////////////////////////////////////////////////*/

    constructor(
        IPoolManager _poolManager,
        ISablierFlowMin _sablierFlow
    ) BaseHook(_poolManager) {
        sablierFlow = _sablierFlow;
    }

    /*//////////////////////////////////////////////////////////////////////////
                                HOOK PERMISSIONS
    //////////////////////////////////////////////////////////////////////////*/

    function getHookPermissions()
        public
        pure
        override
        returns (Hooks.Permissions memory)
    {
        return
            Hooks.Permissions({
                beforeInitialize: false,
                afterInitialize: false,
                beforeAddLiquidity: true,
                afterAddLiquidity: false,
                beforeRemoveLiquidity: false,
                afterRemoveLiquidity: false,
                beforeSwap: true,
                afterSwap: false,
                beforeDonate: false,
                afterDonate: false,
                beforeSwapReturnDelta: false,
                afterSwapReturnDelta: false,
                afterAddLiquidityReturnDelta: false,
                afterRemoveLiquidityReturnDelta: false
            });
    }

    /// @dev Skip hook address validation for testnet deployment
    /// @notice REMOVE THIS FOR PRODUCTION - use CREATE2 to mine correct address
    function validateHookAddress(BaseHook) internal pure override {
        // Intentionally empty - allows deployment to any address for testing
    }

    /*//////////////////////////////////////////////////////////////////////////
                              CORE STRATEGY LOGIC
    //////////////////////////////////////////////////////////////////////////*/

    /// @notice Execute a pre-signed DCA strategy
    /// @param intent The intent struct containing strategy parameters
    /// @param signature The EIP-712 signature from the stream recipient
    function executeStrategy(
        Intent calldata intent,
        bytes calldata signature
    ) external payable {
        // 1. Validate time window
        if (block.number < intent.minBlock) revert TooEarly();
        if (block.number > intent.maxBlock) revert TooLate();

        // 2. Validate signature
        bytes32 structHash = keccak256(
            abi.encode(
                INTENT_TYPEHASH,
                intent.user,
                intent.streamId,
                intent.amount,
                intent.minBlock,
                intent.maxBlock,
                intent.nonce,
                intent.isSwap,
                keccak256(abi.encode(intent.targetPool))
            )
        );
        bytes32 digest = keccak256(
            abi.encodePacked("\x19\x01", _domainSeparator(), structHash)
        );
        address signer = _recover(digest, signature);
        if (signer != intent.user) revert InvalidSignature();

        // 3. Replay protection
        if (executedIntents[structHash]) revert AlreadyExecuted();
        executedIntents[structHash] = true;

        // 4. Verify user is stream recipient
        address recipient = sablierFlow.getRecipient(intent.streamId);
        if (recipient != intent.user) revert NotStreamRecipient();

        // 5. Check stream is active
        ISablierFlowMin.Status status = sablierFlow.statusOf(intent.streamId);
        if (
            status == ISablierFlowMin.Status.VOIDED ||
            status == ISablierFlowMin.Status.PENDING
        ) {
            revert StreamNotActive();
        }

        // 6. Calculate and validate withdrawal fee
        uint256 requiredFee = sablierFlow.calculateMinFeeWei(intent.streamId);
        if (msg.value < requiredFee) revert InsufficientFee();

        // 7. Withdraw from Sablier Flow
        uint128 withdrawnAmount;
        if (intent.amount == 0) {
            withdrawnAmount = sablierFlow.withdrawMax{value: requiredFee}(
                intent.streamId,
                address(this)
            );
        } else {
            sablierFlow.withdraw{value: requiredFee}(
                intent.streamId,
                address(this),
                intent.amount
            );
            withdrawnAmount = intent.amount;
        }
        if (withdrawnAmount == 0) revert ZeroAmount();

        // 8. Get token and approve pool manager
        IERC20 token = sablierFlow.getToken(intent.streamId);
        token.forceApprove(address(poolManager), withdrawnAmount);

        // 9. Execute pool interaction
        bytes memory hookData = abi.encode(intent.minBlock, intent.maxBlock);
        CallbackData memory cbData = CallbackData({
            key: intent.targetPool,
            amount: withdrawnAmount,
            isSwap: intent.isSwap,
            sender: intent.user,
            hookData: hookData
        });

        poolManager.unlock(abi.encode(cbData));

        emit StrategyExecuted(
            cbData.sender,
            intent.streamId,
            cbData.amount,
            cbData.isSwap,
            structHash
        );

        // 10. Refund excess ETH
        uint256 refund = msg.value - requiredFee;
        if (refund > 0) {
            payable(msg.sender).transfer(refund);
        }
    }

    /*//////////////////////////////////////////////////////////////////////////
                              UNLOCK CALLBACK
    //////////////////////////////////////////////////////////////////////////*/

    /// @notice Callback from PoolManager.unlock
    function unlockCallback(
        bytes calldata data
    ) external override returns (bytes memory) {
        require(msg.sender == address(poolManager), "Only PoolManager");

        CallbackData memory cbData = abi.decode(data, (CallbackData));

        if (cbData.isSwap) {
            _executeSwap(cbData);
        } else {
            _executeAddLiquidity(cbData);
        }

        return "";
    }

    function _executeSwap(CallbackData memory cbData) internal {
        // Determine which currency is the stream token
        IERC20 streamToken = sablierFlow.getToken(0); // TODO: get from cbData
        bool tokenIsC0 = Currency.unwrap(cbData.key.currency0) ==
            address(streamToken);

        // Swap the withdrawn token for the other token in the pool
        // MIN_SQRT_PRICE = 4295128739, MAX_SQRT_PRICE = 1461446703485210103287273052203988822378723970342
        SwapParams memory params = SwapParams({
            zeroForOne: tokenIsC0, // If stream token is currency0, we swap 0->1
            amountSpecified: -int256(uint256(cbData.amount)), // Exact input
            sqrtPriceLimitX96: tokenIsC0
                ? uint160(4295128740) // MIN + 1 for 0->1
                : uint160(1461446703485210103287273052203988822378723970341) // MAX - 1 for 1->0
        });

        BalanceDelta delta = poolManager.swap(
            cbData.key,
            params,
            cbData.hookData
        );

        // Settle currency deltas
        _settleDelta(cbData.key.currency0, delta.amount0());
        _settleDelta(cbData.key.currency1, delta.amount1());
    }

    function _executeAddLiquidity(CallbackData memory cbData) internal {
        // Add single-sided liquidity
        ModifyLiquidityParams memory params = ModifyLiquidityParams({
            tickLower: -887220, // Full range (min tick for 1% fee tier)
            tickUpper: 887220, // Full range (max tick for 1% fee tier)
            liquidityDelta: int256(uint256(cbData.amount)),
            salt: bytes32(0)
        });

        (BalanceDelta delta, ) = poolManager.modifyLiquidity(
            cbData.key,
            params,
            cbData.hookData
        );

        // Settle currency deltas
        _settleDelta(cbData.key.currency0, delta.amount0());
        _settleDelta(cbData.key.currency1, delta.amount1());
    }

    /*//////////////////////////////////////////////////////////////////////////
                                  HOOK LOGIC
    //////////////////////////////////////////////////////////////////////////*/

    function _beforeSwap(
        address,
        PoolKey calldata,
        SwapParams calldata,
        bytes calldata hookData
    ) internal view override returns (bytes4, BeforeSwapDelta, uint24) {
        _validateHookData(hookData);
        return (
            BaseHook.beforeSwap.selector,
            BeforeSwapDeltaLibrary.ZERO_DELTA,
            0
        );
    }

    function _beforeAddLiquidity(
        address,
        PoolKey calldata,
        ModifyLiquidityParams calldata,
        bytes calldata hookData
    ) internal view override returns (bytes4) {
        _validateHookData(hookData);
        return BaseHook.beforeAddLiquidity.selector;
    }

    function _validateHookData(bytes calldata hookData) internal view {
        if (hookData.length > 0) {
            (uint256 minB, uint256 maxB) = abi.decode(
                hookData,
                (uint256, uint256)
            );
            if (block.number < minB) revert TooEarly();
            if (block.number > maxB) revert TooLate();
        }
    }

    /*//////////////////////////////////////////////////////////////////////////
                                VIEW FUNCTIONS
    //////////////////////////////////////////////////////////////////////////*/

    /// @notice Check if an intent has been executed
    function isIntentExecuted(bytes32 intentHash) external view returns (bool) {
        return executedIntents[intentHash];
    }

    /// @notice Compute the domain separator
    function domainSeparator() external view returns (bytes32) {
        return _domainSeparator();
    }

    /*//////////////////////////////////////////////////////////////////////////
                              INTERNAL FUNCTIONS
    //////////////////////////////////////////////////////////////////////////*/

    function _domainSeparator() internal view returns (bytes32) {
        return
            keccak256(
                abi.encode(
                    DOMAIN_SEPARATOR_TYPEHASH,
                    keccak256("FlowState"),
                    keccak256("1"),
                    block.chainid,
                    address(this)
                )
            );
    }

    function _recover(
        bytes32 digest,
        bytes memory signature
    ) internal pure returns (address) {
        (uint8 v, bytes32 r, bytes32 s) = _splitSignature(signature);
        return ecrecover(digest, v, r, s);
    }

    function _splitSignature(
        bytes memory sig
    ) internal pure returns (uint8, bytes32, bytes32) {
        require(sig.length == 65, "invalid signature length");
        bytes32 r;
        bytes32 s;
        uint8 v;
        assembly {
            r := mload(add(sig, 32))
            s := mload(add(sig, 64))
            v := byte(0, mload(add(sig, 96)))
        }
        return (v, r, s);
    }

    /// @notice Allow contract to receive ETH for fee refunds
    receive() external payable {}

    /// @notice Settle a currency delta after pool operations
    function _settleDelta(Currency currency, int128 delta) internal {
        if (delta < 0) {
            // We owe tokens to the pool - need to pay
            uint256 amountOwed = uint256(uint128(-delta));
            if (currency.isAddressZero()) {
                // Native ETH - settle with value
                poolManager.settle{value: amountOwed}();
            } else {
                // ERC20 - sync, transfer, then settle
                poolManager.sync(currency);
                IERC20(Currency.unwrap(currency)).safeTransfer(
                    address(poolManager),
                    amountOwed
                );
                poolManager.settle();
            }
        } else if (delta > 0) {
            // Pool owes us tokens - take them
            uint256 amountOwed = uint256(uint128(delta));
            poolManager.take(currency, address(this), amountOwed);
        }
        // delta == 0 means nothing to settle
    }
}
