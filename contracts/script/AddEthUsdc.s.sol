// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console} from "forge-std/Script.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/interfaces/callback/IUnlockCallback.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency, CurrencyLibrary} from "v4-core/types/Currency.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {ModifyLiquidityParams} from "v4-core/types/PoolOperation.sol";
import {
    BalanceDelta,
    BalanceDeltaLibrary
} from "v4-core/types/BalanceDelta.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

contract SimpleHelper is IUnlockCallback {
    using BalanceDeltaLibrary for BalanceDelta;
    IPoolManager public immutable poolManager;

    struct Params {
        PoolKey key;
        int24 tickLower;
        int24 tickUpper;
        int256 liquidityDelta;
    }

    constructor(address _pm) {
        poolManager = IPoolManager(_pm);
    }

    function add(
        PoolKey memory key,
        int24 tl,
        int24 tu,
        int256 ld
    ) external payable {
        poolManager.unlock(abi.encode(Params(key, tl, tu, ld)));
    }

    function unlockCallback(
        bytes calldata data
    ) external override returns (bytes memory) {
        require(msg.sender == address(poolManager));
        Params memory p = abi.decode(data, (Params));

        (BalanceDelta delta, ) = poolManager.modifyLiquidity(
            p.key,
            ModifyLiquidityParams(
                p.tickLower,
                p.tickUpper,
                p.liquidityDelta,
                bytes32(0)
            ),
            ""
        );

        int128 a0 = delta.amount0();
        int128 a1 = delta.amount1();

        if (a0 < 0) {
            uint256 pay = uint256(uint128(-a0));
            if (Currency.unwrap(p.key.currency0) == address(0)) {
                poolManager.settle{value: pay}();
            } else {
                poolManager.sync(p.key.currency0);
                IERC20(Currency.unwrap(p.key.currency0)).transfer(
                    address(poolManager),
                    pay
                );
                poolManager.settle();
            }
        }
        if (a1 < 0) {
            uint256 pay = uint256(uint128(-a1));
            poolManager.sync(p.key.currency1);
            IERC20(Currency.unwrap(p.key.currency1)).transfer(
                address(poolManager),
                pay
            );
            poolManager.settle();
        }
        return "";
    }
    receive() external payable {}
}

/**
 * Add liquidity to ETH/USDC only
 * liquidityDelta = 1e6 = needs ~1e6 raw of each = ~1 USDC
 */
contract AddEthUsdc is Script {
    address constant PM = 0xE03A1074c86CFeDd5C142C4F04F1a1536e203543;
    address constant HOOK = 0x43af75a107BfAF92a3dFAbCD093Eb7f5651a4880;
    address constant USDC = 0x1c7D4B196Cb0C7B01d743Fbc6116a902379C7238;

    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        console.log("Adding liquidity to ETH/USDC...");

        vm.startBroadcast(pk);

        SimpleHelper h = new SimpleHelper(PM);
        IERC20(USDC).transfer(address(h), 2 * 1e6); // 2 USDC

        int24 tl = (TickMath.MIN_TICK / 60) * 60;
        int24 tu = (TickMath.MAX_TICK / 60) * 60;

        h.add{value: 0.001 ether}(
            PoolKey({
                currency0: Currency.wrap(address(0)),
                currency1: Currency.wrap(USDC),
                fee: 3000,
                tickSpacing: 60,
                hooks: IHooks(HOOK)
            }),
            tl,
            tu,
            1e6
        );

        vm.stopBroadcast();
        console.log("SUCCESS! ETH/USDC now has liquidity.");
    }
}
