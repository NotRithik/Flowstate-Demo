// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console} from "forge-std/Script.sol";
import {FlowStateHook} from "../src/FlowStateHook.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {IHooks} from "v4-core/interfaces/IHooks.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {ISablierFlowMin} from "../src/interfaces/ISablierFlowMin.sol";

contract DebugIntent is Script {
    FlowStateHook hook =
        FlowStateHook(payable(0xb5f4c4286c77695577f0aB434487d58969BF8880));
    address user = 0xc929959b439b6FC2Eb53e7CeB602297fF3147146;
    ISablierFlowMin sablier =
        ISablierFlowMin(0xde489096eC9C718358c52a8BBe4ffD74857356e9);

    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        address relayer = vm.addr(pk);

        console.log("Relayer:", relayer);

        // Reconstruct the intent from logs
        PoolKey memory key = PoolKey({
            currency0: Currency.wrap(address(0)),
            currency1: Currency.wrap(
                0x1c7D4B196Cb0C7B01d743Fbc6116a902379C7238
            ),
            fee: 3000,
            tickSpacing: 60,
            hooks: IHooks(address(hook))
        });

        FlowStateHook.Intent memory intent = FlowStateHook.Intent({
            user: user,
            streamId: 76,
            amount: 0,
            minBlock: 10153502,
            maxBlock: 10160702,
            nonce: 1769753314330,
            isSwap: false,
            targetPool: key
        });

        bytes memory signature = vm.parseBytes(
            "0xa239e62de87f192a2d28cd5799d31c440b3c48bb7bfa5629bdb2b27d3439706154ed5ccb1555fc9ba3637e839b1387b7e31483cd45cf91a3c942bf19370285171b"
        );

        // Calculate fee
        uint256 fee = sablier.calculateMinFeeWei(76);
        console.log("Fee required:", fee);

        vm.startBroadcast(pk);

        // Fund the hook with ETH via transfer (more realistic for dry run)
        payable(address(hook)).transfer(0.1 ether);
        console.log("Hook funded with 0.1 ETH");

        // Try calling executeStrategy
        console.log("Calling executeStrategy...");
        try hook.executeStrategy{value: fee}(intent, signature) {
            console.log("Success!");
        } catch Error(string memory reason) {
            console.log("Revert reason:", reason);
        } catch (bytes memory lowLevelData) {
            console.log("Low level revert");
            console.logBytes(lowLevelData);
        }
        vm.stopBroadcast();
    }
}
