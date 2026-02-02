// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console} from "forge-std/Script.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/interfaces/callback/IUnlockCallback.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency, CurrencyLibrary} from "v4-core/types/Currency.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {ModifyLiquidityParams} from "v4-core/types/PoolOperation.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

contract RemoveLiqHelper2 is IUnlockCallback {
    using CurrencyLibrary for Currency;
    IPoolManager public immutable pm;
    PoolKey public key;
    int256 public liquidityDelta;
    address public recipient;

    constructor(IPoolManager _pm) {
        pm = _pm;
    }

    function remove(
        PoolKey memory _key,
        int256 _liq,
        address _recipient
    ) external {
        key = _key;
        liquidityDelta = _liq;
        recipient = _recipient;
        pm.unlock("");
    }

    function unlockCallback(bytes calldata) external returns (bytes memory) {
        ModifyLiquidityParams memory params = ModifyLiquidityParams({
            tickLower: -887220,
            tickUpper: 887220,
            liquidityDelta: liquidityDelta,
            salt: bytes32(0)
        });
        (BalanceDelta delta, ) = pm.modifyLiquidity(key, params, "");

        if (delta.amount0() > 0) {
            pm.take(
                key.currency0,
                recipient,
                uint256(uint128(delta.amount0()))
            );
        }
        if (delta.amount1() > 0) {
            pm.take(
                key.currency1,
                recipient,
                uint256(uint128(delta.amount1()))
            );
        }
        return "";
    }
    receive() external payable {}
}

contract AddLiqHelper2 is IUnlockCallback {
    using CurrencyLibrary for Currency;
    IPoolManager public immutable pm;
    PoolKey public key;
    int256 public liquidityDelta;

    constructor(IPoolManager _pm) {
        pm = _pm;
    }

    function add(PoolKey memory _key, int256 _liq) external payable {
        key = _key;
        liquidityDelta = _liq;
        pm.unlock("");
    }

    function unlockCallback(bytes calldata) external returns (bytes memory) {
        ModifyLiquidityParams memory params = ModifyLiquidityParams({
            tickLower: -887220,
            tickUpper: 887220,
            liquidityDelta: liquidityDelta,
            salt: bytes32(0)
        });
        (BalanceDelta delta, ) = pm.modifyLiquidity(key, params, "");

        if (delta.amount0() < 0) {
            uint256 amt = uint256(uint128(-delta.amount0()));
            if (key.currency0.isAddressZero()) {
                pm.settle{value: amt}();
            } else {
                pm.sync(key.currency0);
                IERC20(Currency.unwrap(key.currency0)).transfer(
                    address(pm),
                    amt
                );
                pm.settle();
            }
        }
        if (delta.amount1() < 0) {
            uint256 amt = uint256(uint128(-delta.amount1()));
            pm.sync(key.currency1);
            IERC20(Currency.unwrap(key.currency1)).transfer(address(pm), amt);
            pm.settle();
        }
        return "";
    }
    receive() external payable {}
}

contract MigrateEthWbtc is Script {
    address constant PM = 0xE03A1074c86CFeDd5C142C4F04F1a1536e203543;
    address constant OLD_HOOK = 0x43af75a107BfAF92a3dFAbCD093Eb7f5651a4880;
    address constant NEW_HOOK = 0xb5f4c4286c77695577f0aB434487d58969BF8880;
    address constant WBTC = 0x52eeA312378ef46140EBE67dE8a143BA2304FD7C;

    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(pk);
        IPoolManager pm = IPoolManager(PM);

        console.log("=== Migrate ETH/WBTC Liquidity ===");

        vm.startBroadcast(pk);

        RemoveLiqHelper2 remover = new RemoveLiqHelper2(pm);
        AddLiqHelper2 adder = new AddLiqHelper2(pm);

        PoolKey memory oldKey = PoolKey({
            currency0: Currency.wrap(address(0)),
            currency1: Currency.wrap(WBTC),
            fee: 3000,
            tickSpacing: 60,
            hooks: IHooks(OLD_HOOK)
        });

        console.log("Removing from old pool...");
        remover.remove(oldKey, -50000, address(adder));

        uint256 wbtcBal = IERC20(WBTC).balanceOf(address(adder));
        console.log("WBTC recovered:", wbtcBal);

        PoolKey memory newKey = PoolKey({
            currency0: Currency.wrap(address(0)),
            currency1: Currency.wrap(WBTC),
            fee: 3000,
            tickSpacing: 60,
            hooks: IHooks(NEW_HOOK)
        });

        console.log("Adding to new pool...");
        adder.add{value: 0.001 ether}(newKey, 50000);

        console.log("SUCCESS: ETH/WBTC migrated!");

        vm.stopBroadcast();
    }
}
