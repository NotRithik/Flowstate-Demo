// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console} from "forge-std/Script.sol";
import {FlowStateHook} from "../src/FlowStateHook.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {ISablierFlowMin} from "../src/interfaces/ISablierFlowMin.sol";
import {Hooks} from "v4-core/libraries/Hooks.sol";

contract DeployFlowStateHook is Script {
    // Sepolia Addresses
    address constant POOL_MANAGER = 0xE03A1074c86CFeDd5C142C4F04F1a1536e203543;
    address constant SABLIER_FLOW = 0xde489096eC9C718358c52a8BBe4ffD74857356e9;

    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");

        console.log("Deploying FlowStateHook to Sepolia...");
        console.log("PoolManager:", POOL_MANAGER);
        console.log("SablierFlow:", SABLIER_FLOW);

        vm.startBroadcast(deployerPrivateKey);

        // Deploy the hook
        // Note: Hook address must have specific bits set for permissions
        // For production, use CREATE2 with proper salt to get correct address
        FlowStateHook hook = new FlowStateHook(
            IPoolManager(POOL_MANAGER),
            ISablierFlowMin(SABLIER_FLOW)
        );

        console.log("FlowStateHook deployed at:", address(hook));

        vm.stopBroadcast();
    }
}
