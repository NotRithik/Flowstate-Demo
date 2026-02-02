// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console} from "forge-std/Script.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/interfaces/callback/IUnlockCallback.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency, CurrencyLibrary} from "v4-core/types/Currency.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {ModifyLiquidityParams} from "v4-core/types/PoolOperation.sol";
import {
    BalanceDelta,
    BalanceDeltaLibrary
} from "v4-core/types/BalanceDelta.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/**
 * @title LiquidityHelper
 * @notice Helper contract using v4's unlock pattern
 */
contract LiquidityHelper is IUnlockCallback {
    using CurrencyLibrary for Currency;
    using BalanceDeltaLibrary for BalanceDelta;

    IPoolManager public immutable poolManager;

    struct AddLiquidityParams {
        PoolKey key;
        int24 tickLower;
        int24 tickUpper;
        int256 liquidityDelta;
    }

    constructor(address _poolManager) {
        poolManager = IPoolManager(_poolManager);
    }

    function addLiquidity(
        PoolKey memory key,
        int24 tickLower,
        int24 tickUpper,
        int256 liquidityDelta
    ) external payable {
        poolManager.unlock(
            abi.encode(
                AddLiquidityParams({
                    key: key,
                    tickLower: tickLower,
                    tickUpper: tickUpper,
                    liquidityDelta: liquidityDelta
                })
            )
        );
    }

    function unlockCallback(
        bytes calldata data
    ) external override returns (bytes memory) {
        require(msg.sender == address(poolManager), "Not pool manager");

        AddLiquidityParams memory params = abi.decode(
            data,
            (AddLiquidityParams)
        );

        (BalanceDelta delta, ) = poolManager.modifyLiquidity(
            params.key,
            ModifyLiquidityParams({
                tickLower: params.tickLower,
                tickUpper: params.tickUpper,
                liquidityDelta: params.liquidityDelta,
                salt: bytes32(0)
            }),
            ""
        );

        int128 amount0 = delta.amount0();
        int128 amount1 = delta.amount1();

        // Settle currency0
        if (amount0 < 0) {
            uint256 toPay = uint256(uint128(-amount0));
            if (Currency.unwrap(params.key.currency0) == address(0)) {
                poolManager.settle{value: toPay}();
            } else {
                IERC20 token = IERC20(Currency.unwrap(params.key.currency0));
                poolManager.sync(params.key.currency0);
                token.transfer(address(poolManager), toPay);
                poolManager.settle();
            }
        } else if (amount0 > 0) {
            poolManager.take(
                params.key.currency0,
                address(this),
                uint256(uint128(amount0))
            );
        }

        // Settle currency1
        if (amount1 < 0) {
            uint256 toPay = uint256(uint128(-amount1));
            IERC20 token = IERC20(Currency.unwrap(params.key.currency1));
            poolManager.sync(params.key.currency1);
            token.transfer(address(poolManager), toPay);
            poolManager.settle();
        } else if (amount1 > 0) {
            poolManager.take(
                params.key.currency1,
                address(this),
                uint256(uint128(amount1))
            );
        }

        return "";
    }

    receive() external payable {}
}

/**
 * @title AddLiquidity
 * @notice Adds liquidity with CORRECT math for each pool
 *
 * User balances:
 *   ETH:  0.33   = 330000000000000000 wei (18 dec)
 *   USDC: 22     = 22000000 raw (6 dec)
 *   WBTC: 0.0107 = 1070000 raw (8 dec)  <-- CONSTRAINING FACTOR
 *
 * With 1:1 sqrtPriceX96 and full range:
 *   liquidityDelta ≈ raw amount of each token needed
 *
 * Safe liquidity per pool:
 *   ETH/USDC:  1e6 (needs 1 USDC) ✅ ALREADY DONE
 *   ETH/WBTC:  5e4 (needs 0.0005 WBTC)
 *   USDC/WBTC: 5e4 (needs 0.0005 WBTC)
 *   Total WBTC needed: 0.001 WBTC = 100000 raw
 */
contract AddLiquidity is Script {
    using PoolIdLibrary for PoolKey;

    address constant POOL_MANAGER = 0xE03A1074c86CFeDd5C142C4F04F1a1536e203543;
    address constant HOOK = 0xb5f4c4286c77695577f0aB434487d58969BF8880;
    address constant USDC = 0x1c7D4B196Cb0C7B01d743Fbc6116a902379C7238;
    address constant WBTC = 0x52eeA312378ef46140EBE67dE8a143BA2304FD7C;

    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        console.log("=== Add Liquidity (WBTC pools only) ===");
        console.log("Deployer:", deployer);
        console.log("");
        console.log("ETH/USDC already has liquidity from previous run!");
        console.log("");

        vm.startBroadcast(deployerPrivateKey);

        LiquidityHelper helper = new LiquidityHelper(POOL_MANAGER);
        console.log("Helper:", address(helper));

        // Send WBTC to helper: 150000 raw = 0.0015 WBTC (safe buffer)
        // Only need 100000 (0.001) total for both WBTC pools
        uint256 wbtcToSend = 150000; // 0.0015 WBTC
        IERC20(WBTC).transfer(address(helper), wbtcToSend);
        console.log("Sent WBTC:", wbtcToSend, "raw (0.0015 WBTC)");

        // Send some USDC for USDC/WBTC pool: 100000 raw = 0.1 USDC
        uint256 usdcToSend = 100000;
        IERC20(USDC).transfer(address(helper), usdcToSend);
        console.log("Sent USDC:", usdcToSend, "raw (0.1 USDC)");

        IHooks hook = IHooks(HOOK);
        int24 tickLower = (TickMath.MIN_TICK / 60) * 60;
        int24 tickUpper = (TickMath.MAX_TICK / 60) * 60;

        // WBTC pools use smaller liquidity: 5e4
        // This needs ~50000 raw of each token
        // For WBTC (8 dec): 50000 raw = 0.0005 WBTC ✅
        int256 wbtcPoolLiquidity = 5e4;

        // --- ETH/WBTC ---
        console.log("");
        console.log("Adding to ETH/WBTC...");
        console.log("  liquidityDelta:", uint256(wbtcPoolLiquidity));
        console.log("  Expected WBTC needed: ~50000 raw (0.0005 WBTC)");

        helper.addLiquidity{value: 0.001 ether}(
            PoolKey({
                currency0: Currency.wrap(address(0)),
                currency1: Currency.wrap(WBTC),
                fee: 3000,
                tickSpacing: 60,
                hooks: hook
            }),
            tickLower,
            tickUpper,
            wbtcPoolLiquidity
        );
        console.log("  SUCCESS!");

        // --- USDC/WBTC ---
        console.log("");
        console.log("Adding to USDC/WBTC...");
        console.log("  liquidityDelta:", uint256(wbtcPoolLiquidity));
        console.log("  Expected WBTC needed: ~50000 raw (0.0005 WBTC)");
        console.log("  Expected USDC needed: ~50000 raw (0.05 USDC)");

        helper.addLiquidity(
            PoolKey({
                currency0: Currency.wrap(USDC),
                currency1: Currency.wrap(WBTC),
                fee: 3000,
                tickSpacing: 60,
                hooks: hook
            }),
            tickLower,
            tickUpper,
            wbtcPoolLiquidity
        );
        console.log("  SUCCESS!");

        vm.stopBroadcast();

        console.log("");
        console.log("=== ALL POOLS NOW HAVE LIQUIDITY! ===");
        console.log("Refresh FlowState frontend to see updated TVL.");
    }
}
