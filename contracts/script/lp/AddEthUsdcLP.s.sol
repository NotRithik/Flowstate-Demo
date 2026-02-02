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

contract EthUsdcHelper is IUnlockCallback {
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

        // Settle currency0 (ETH)
        if (delta.amount0() < 0) {
            pm.settle{value: uint256(uint128(-delta.amount0()))}();
        }
        // Settle currency1 (USDC)
        if (delta.amount1() < 0) {
            pm.sync(key.currency1);
            IERC20(Currency.unwrap(key.currency1)).transfer(
                address(pm),
                uint256(uint128(-delta.amount1()))
            );
            pm.settle();
        }
        return "";
    }
    receive() external payable {}
}

contract AddEthUsdcLP is Script {
    address constant PM = 0xE03A1074c86CFeDd5C142C4F04F1a1536e203543;
    address constant HOOK = 0xb5f4c4286c77695577f0aB434487d58969BF8880;
    address constant USDC = 0x1c7D4B196Cb0C7B01d743Fbc6116a902379C7238;

    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(pk);

        console.log("=== ETH/USDC Liquidity ===");
        console.log("Deployer:", deployer);

        vm.startBroadcast(pk);

        EthUsdcHelper h = new EthUsdcHelper(IPoolManager(PM));

        // Send USDC to helper
        uint256 usdcBal = IERC20(USDC).balanceOf(deployer);
        console.log("USDC balance:", usdcBal);

        uint256 usdcToSend = usdcBal > 5e6 ? 5e6 : usdcBal; // 5 USDC max
        if (usdcToSend > 0) {
            IERC20(USDC).transfer(address(h), usdcToSend);
        }

        PoolKey memory key = PoolKey({
            currency0: Currency.wrap(address(0)),
            currency1: Currency.wrap(USDC),
            fee: 3000,
            tickSpacing: 60,
            hooks: IHooks(HOOK)
        });

        // Add liquidity - use small liquidity to match available USDC
        // 1e6 liquidity ~= 1 USDC worth on full-range for 1:1 pool
        h.add{value: 0.001 ether}(key, 1e6);

        console.log("SUCCESS: ETH/USDC liquidity added!");

        vm.stopBroadcast();
    }
}
