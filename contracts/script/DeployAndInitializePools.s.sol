// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console} from "forge-std/Script.sol";
import {FlowStateHook} from "../src/FlowStateHook.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {ISablierFlowMin} from "../src/interfaces/ISablierFlowMin.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";

/**
 * @title DeployAndInitializePools
 * @notice Deploys FlowStateHook and initializes Uniswap v4 pools on Sepolia
 *
 * Pools: ETH/USDC, ETH/WBTC, WBTC/USDC
 *
 * Usage:
 *   export PRIVATE_KEY="your_private_key"
 *   export RPC_URL="https://sepolia.infura.io/v3/YOUR_KEY"
 *   forge script script/DeployAndInitializePools.s.sol:DeployAndInitializePools \
 *     --rpc-url $RPC_URL --broadcast
 */
contract DeployAndInitializePools is Script {
    using PoolIdLibrary for PoolKey;

    // ============ Sepolia Addresses ============
    address constant POOL_MANAGER = 0xE03A1074c86CFeDd5C142C4F04F1a1536e203543;
    address constant SABLIER_FLOW = 0xde489096eC9C718358c52a8BBe4ffD74857356e9;

    // Tokens
    address constant USDC = 0x1c7D4B196Cb0C7B01d743Fbc6116a902379C7238;
    address constant WBTC = 0x52eeA312378ef46140EBE67dE8a143BA2304FD7C;
    // Native ETH = address(0)

    // Starting prices (Q64.96 format)
    uint160 constant SQRT_PRICE_ETH_USDC = 1369154063846529778953886; // ~3000 USDC/ETH
    uint160 constant SQRT_PRICE_ETH_WBTC = 4295128740000000000000000; // ~0.05 WBTC/ETH
    uint160 constant SQRT_PRICE_WBTC_USDC = 27941561431706340000000000; // ~60000 USDC/WBTC

    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        console.log("=== FlowState Deployment ===");
        console.log("Deployer:", deployer);

        vm.startBroadcast(deployerPrivateKey);

        // Deploy FlowStateHook
        FlowStateHook hook = new FlowStateHook(
            IPoolManager(POOL_MANAGER),
            ISablierFlowMin(SABLIER_FLOW)
        );
        console.log("FlowStateHook:", address(hook));

        IPoolManager pm = IPoolManager(POOL_MANAGER);

        // Pool 1: ETH/USDC (0.30% fee)
        {
            PoolKey memory key = PoolKey({
                currency0: Currency.wrap(address(0)), // Native ETH
                currency1: Currency.wrap(USDC),
                fee: 3000,
                tickSpacing: 60,
                hooks: hook
            });
            pm.initialize(key, SQRT_PRICE_ETH_USDC);
            console.log(
                "ETH/USDC Pool ID:",
                vm.toString(PoolId.unwrap(key.toId()))
            );
        }

        // Pool 2: ETH/WBTC (0.30% fee)
        {
            PoolKey memory key = PoolKey({
                currency0: Currency.wrap(address(0)), // Native ETH
                currency1: Currency.wrap(WBTC),
                fee: 3000,
                tickSpacing: 60,
                hooks: hook
            });
            pm.initialize(key, SQRT_PRICE_ETH_WBTC);
            console.log(
                "ETH/WBTC Pool ID:",
                vm.toString(PoolId.unwrap(key.toId()))
            );
        }

        // Pool 3: WBTC/USDC (0.30% fee)
        {
            PoolKey memory key = PoolKey({
                currency0: Currency.wrap(USDC),
                currency1: Currency.wrap(WBTC),
                fee: 3000,
                tickSpacing: 60,
                hooks: hook
            });
            pm.initialize(key, SQRT_PRICE_WBTC_USDC);
            console.log(
                "WBTC/USDC Pool ID:",
                vm.toString(PoolId.unwrap(key.toId()))
            );
        }

        vm.stopBroadcast();

        console.log("");
        console.log(
            "Update frontend/hooks/useUniswapPools.ts with hook:",
            address(hook)
        );
    }
}
