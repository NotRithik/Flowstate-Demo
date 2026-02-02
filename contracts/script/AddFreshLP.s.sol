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

contract FreshLPHelper is IUnlockCallback {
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
        // Settle currency1 (ERC20)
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

contract AddFreshLP is Script {
    address constant PM = 0xE03A1074c86CFeDd5C142C4F04F1a1536e203543;
    address constant NEW_HOOK = 0xb5f4c4286c77695577f0aB434487d58969BF8880;
    address constant USDC = 0x1c7D4B196Cb0C7B01d743Fbc6116a902379C7238;
    address constant WBTC = 0x52eeA312378ef46140EBE67dE8a143BA2304FD7C;

    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(pk);
        IPoolManager pm = IPoolManager(PM);

        console.log("=== Add Fresh Liquidity to New Pools ===");
        console.log("Deployer:", deployer);
        console.log("ETH bal:", deployer.balance);
        console.log("USDC bal:", IERC20(USDC).balanceOf(deployer));
        console.log("WBTC bal:", IERC20(WBTC).balanceOf(deployer));

        vm.startBroadcast(pk);

        // Deploy helper
        FreshLPHelper h = new FreshLPHelper(pm);

        // Transfer tokens to helper - send half of each
        uint256 usdcBal = IERC20(USDC).balanceOf(deployer);
        uint256 wbtcBal = IERC20(WBTC).balanceOf(deployer);

        if (usdcBal > 2e6) {
            // Need at least 2 USDC
            IERC20(USDC).transfer(address(h), usdcBal / 2);
            console.log("Sent USDC to helper:", usdcBal / 2);
        }
        if (wbtcBal > 100000) {
            // Need at least some WBTC
            IERC20(WBTC).transfer(address(h), wbtcBal / 2);
            console.log("Sent WBTC to helper:", wbtcBal / 2);
        }

        // Pool 1: ETH/USDC
        {
            PoolKey memory key = PoolKey({
                currency0: Currency.wrap(address(0)),
                currency1: Currency.wrap(USDC),
                fee: 3000,
                tickSpacing: 60,
                hooks: IHooks(NEW_HOOK)
            });
            // Use 5e5 liquidity (500k units) - matches available tokens
            h.add{value: 0.01 ether}(key, 5e5);
            console.log("ETH/USDC liquidity added!");
        }

        // Pool 2: ETH/WBTC
        {
            PoolKey memory key = PoolKey({
                currency0: Currency.wrap(address(0)),
                currency1: Currency.wrap(WBTC),
                fee: 3000,
                tickSpacing: 60,
                hooks: IHooks(NEW_HOOK)
            });
            h.add{value: 0.01 ether}(key, 3e5);
            console.log("ETH/WBTC liquidity added!");
        }

        // Pool 3: USDC/WBTC
        {
            address c0 = USDC < WBTC ? USDC : WBTC;
            address c1 = USDC < WBTC ? WBTC : USDC;

            PoolKey memory key = PoolKey({
                currency0: Currency.wrap(c0),
                currency1: Currency.wrap(c1),
                fee: 3000,
                tickSpacing: 60,
                hooks: IHooks(NEW_HOOK)
            });
            h.add(key, 2e5);
            console.log("USDC/WBTC liquidity added!");
        }

        console.log("=== SUCCESS: All pools have fresh liquidity! ===");

        vm.stopBroadcast();
    }
}
