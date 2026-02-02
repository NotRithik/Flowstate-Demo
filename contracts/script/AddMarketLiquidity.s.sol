// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "forge-std/Script.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {IUnlockCallback} from "v4-core/interfaces/callback/IUnlockCallback.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency, CurrencyLibrary} from "v4-core/types/Currency.sol";
import {BalanceDelta} from "v4-core/types/BalanceDelta.sol";
import {ModifyLiquidityParams} from "v4-core/types/PoolOperation.sol";
import {
    TransientStateLibrary
} from "v4-core/libraries/TransientStateLibrary.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";

// Market price helper to add realistic liquidity
contract MarketLiquidityHelper is IUnlockCallback {
    using TransientStateLibrary for IPoolManager;
    using CurrencyLibrary for Currency;

    IPoolManager public immutable poolManager;

    struct LiquidityData {
        PoolKey key;
        int24 tickLower;
        int24 tickUpper;
        int256 liquidityDelta;
    }

    constructor(IPoolManager _poolManager) {
        poolManager = _poolManager;
    }

    function addLiquidity(
        PoolKey memory key,
        int24 tickLower,
        int24 tickUpper,
        int256 liquidityDelta
    ) external payable {
        LiquidityData memory data = LiquidityData({
            key: key,
            tickLower: tickLower,
            tickUpper: tickUpper,
            liquidityDelta: liquidityDelta
        });
        poolManager.unlock(abi.encode(data));
    }

    function unlockCallback(
        bytes calldata rawData
    ) external returns (bytes memory) {
        require(msg.sender == address(poolManager), "Only PoolManager");

        LiquidityData memory data = abi.decode(rawData, (LiquidityData));

        ModifyLiquidityParams memory params = ModifyLiquidityParams({
            tickLower: data.tickLower,
            tickUpper: data.tickUpper,
            liquidityDelta: data.liquidityDelta,
            salt: bytes32(0)
        });

        (BalanceDelta delta, ) = poolManager.modifyLiquidity(
            data.key,
            params,
            ""
        );

        // Handle settlements
        if (delta.amount0() < 0) {
            uint256 amount = uint256(uint128(-delta.amount0()));
            if (data.key.currency0.isAddressZero()) {
                poolManager.settle{value: amount}();
            } else {
                poolManager.sync(data.key.currency0);
                IERC20(Currency.unwrap(data.key.currency0)).transfer(
                    address(poolManager),
                    amount
                );
                poolManager.settle();
            }
        }

        if (delta.amount1() < 0) {
            uint256 amount = uint256(uint128(-delta.amount1()));
            if (data.key.currency1.isAddressZero()) {
                poolManager.settle{value: amount}();
            } else {
                poolManager.sync(data.key.currency1);
                IERC20(Currency.unwrap(data.key.currency1)).transfer(
                    address(poolManager),
                    amount
                );
                poolManager.settle();
            }
        }

        // Take any positive deltas
        if (delta.amount0() > 0) {
            poolManager.take(
                data.key.currency0,
                address(this),
                uint256(uint128(delta.amount0()))
            );
        }
        if (delta.amount1() > 0) {
            poolManager.take(
                data.key.currency1,
                address(this),
                uint256(uint128(delta.amount1()))
            );
        }

        return "";
    }

    receive() external payable {}
}

contract AddMarketLiquidity is Script {
    using CurrencyLibrary for Currency;

    // Sepolia addresses
    address constant POOL_MANAGER = 0xE03A1074c86CFeDd5C142C4F04F1a1536e203543;
    address constant NEW_HOOK = 0xb5f4c4286c77695577f0aB434487d58969BF8880;

    // Test tokens on Sepolia
    address constant USDC = 0x1c7D4B196Cb0C7B01d743Fbc6116a902379C7238;
    address constant WBTC = 0x92f3B59a79bFf5dc60c0d59eA13a44D082B2bdFC;

    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        console.log("=== Adding Market Price Liquidity ===");
        console.log("Deployer:", deployer);
        console.log("Hook:", NEW_HOOK);

        vm.startBroadcast(deployerPrivateKey);

        // Deploy helper
        IPoolManager pm = IPoolManager(POOL_MANAGER);
        MarketLiquidityHelper helper = new MarketLiquidityHelper(pm);
        console.log("Helper deployed:", address(helper));

        // Approve tokens to helper
        IERC20(USDC).approve(address(helper), type(uint256).max);
        IERC20(WBTC).approve(address(helper), type(uint256).max);

        // Transfer tokens to helper for liquidity
        uint256 usdcBalance = IERC20(USDC).balanceOf(deployer);
        uint256 wbtcBalance = IERC20(WBTC).balanceOf(deployer);

        console.log("USDC balance:", usdcBalance);
        console.log("WBTC balance:", wbtcBalance);

        // Use 50% of each balance for liquidity
        uint256 usdcForLiquidity = usdcBalance / 2;
        uint256 wbtcForLiquidity = wbtcBalance / 2;

        if (usdcForLiquidity > 0) {
            IERC20(USDC).transfer(address(helper), usdcForLiquidity);
        }
        if (wbtcForLiquidity > 0) {
            IERC20(WBTC).transfer(address(helper), wbtcForLiquidity);
        }

        // Pool 1: ETH/USDC (currency0=ETH, currency1=USDC)
        // Market price: ~3000 USDC per ETH
        // Full range liquidity
        {
            PoolKey memory key = PoolKey({
                currency0: Currency.wrap(address(0)),
                currency1: Currency.wrap(USDC),
                fee: 3000,
                tickSpacing: 60,
                hooks: IHooks(NEW_HOOK)
            });

            // Full range ticks for 0.3% fee tier (tickSpacing=60)
            int24 tickLower = -887220;
            int24 tickUpper = 887220;

            // Add liquidity with ETH value
            // Using 0.002 ETH worth of liquidity
            int256 liquidityDelta = 1e15; // Reasonable liquidity amount

            helper.addLiquidity{value: 0.002 ether}(
                key,
                tickLower,
                tickUpper,
                liquidityDelta
            );
            console.log("ETH/USDC liquidity added");
        }

        // Pool 2: ETH/WBTC (currency0=ETH, currency1=WBTC)
        {
            PoolKey memory key = PoolKey({
                currency0: Currency.wrap(address(0)),
                currency1: Currency.wrap(WBTC),
                fee: 3000,
                tickSpacing: 60,
                hooks: IHooks(NEW_HOOK)
            });

            int24 tickLower = -887220;
            int24 tickUpper = 887220;
            int256 liquidityDelta = 1e15;

            helper.addLiquidity{value: 0.002 ether}(
                key,
                tickLower,
                tickUpper,
                liquidityDelta
            );
            console.log("ETH/WBTC liquidity added");
        }

        // Pool 3: USDC/WBTC (currency0=USDC, currency1=WBTC since USDC < WBTC by address)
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

            int24 tickLower = -887220;
            int24 tickUpper = 887220;
            int256 liquidityDelta = 1e12; // Smaller for stablecoin/BTC pair

            helper.addLiquidity(key, tickLower, tickUpper, liquidityDelta);
            console.log("USDC/WBTC liquidity added");
        }

        vm.stopBroadcast();

        console.log("");
        console.log("=== SUCCESS ===");
        console.log("Liquidity added to all three pools!");
    }
}
