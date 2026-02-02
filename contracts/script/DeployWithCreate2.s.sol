// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script, console} from "forge-std/Script.sol";
import {FlowStateHook} from "../src/FlowStateHook.sol";
import {HookMiner} from "../src/HookMiner.sol";
import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {ISablierFlowMin} from "../src/interfaces/ISablierFlowMin.sol";
import {PoolKey} from "v4-core/types/PoolKey.sol";
import {Currency} from "v4-core/types/Currency.sol";
import {PoolId, PoolIdLibrary} from "v4-core/types/PoolId.sol";
import {Hooks} from "v4-core/libraries/Hooks.sol";

/**
 * @title DeployWithCreate2
 * @notice Deploys FlowStateHook using CREATE2 with salt mining for correct address bits
 */
contract DeployWithCreate2 is Script {
    using PoolIdLibrary for PoolKey;

    // Sepolia addresses
    address constant POOL_MANAGER = 0xE03A1074c86CFeDd5C142C4F04F1a1536e203543;
    address constant SABLIER_FLOW = 0xde489096eC9C718358c52a8BBe4ffD74857356e9;

    // CREATE2 deterministic deployer (same on all chains)
    address constant CREATE2_DEPLOYER =
        0x4e59b44847b379578588920cA78FbF26c0B4956C;

    // Tokens
    address constant USDC = 0x1c7D4B196Cb0C7B01d743Fbc6116a902379C7238;
    address constant WBTC = 0x52eeA312378ef46140EBE67dE8a143BA2304FD7C;

    // sqrtPriceX96 for reasonable testnet prices
    uint160 constant SQRT_PRICE_1_1 = 79228162514264337593543950336;

    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        console.log("=== FlowState CREATE2 Deployment ===");
        console.log("Deployer:", deployer);

        // Calculate required hook flags
        // beforeAddLiquidity + beforeSwap = 0x0500
        uint160 flags = uint160(
            Hooks.BEFORE_ADD_LIQUIDITY_FLAG | Hooks.BEFORE_SWAP_FLAG
        );
        console.log("Required flags:", uint256(flags));

        // Get creation code and constructor args
        bytes memory creationCode = type(FlowStateHook).creationCode;
        bytes memory constructorArgs = abi.encode(
            IPoolManager(POOL_MANAGER),
            ISablierFlowMin(SABLIER_FLOW)
        );

        // Mine the salt
        console.log("Mining salt for correct hook address...");
        (address hookAddress, bytes32 salt) = HookMiner.find(
            CREATE2_DEPLOYER,
            flags,
            creationCode,
            constructorArgs
        );

        console.log("Found address:", hookAddress);
        console.log("Salt:", vm.toString(salt));

        vm.startBroadcast(deployerPrivateKey);

        // Deploy using CREATE2
        bytes memory bytecode = abi.encodePacked(creationCode, constructorArgs);
        address deployed;
        assembly {
            deployed := create2(0, add(bytecode, 0x20), mload(bytecode), salt)
        }
        require(deployed == hookAddress, "CREATE2 address mismatch");
        console.log("Hook deployed to:", deployed);

        FlowStateHook hook = FlowStateHook(payable(deployed));
        IPoolManager pm = IPoolManager(POOL_MANAGER);

        // Initialize pools
        console.log("Initializing pools...");

        // Pool 1: ETH/USDC
        {
            PoolKey memory key = PoolKey({
                currency0: Currency.wrap(address(0)),
                currency1: Currency.wrap(USDC),
                fee: 3000,
                tickSpacing: 60,
                hooks: hook
            });
            pm.initialize(key, SQRT_PRICE_1_1);
            console.log("ETH/USDC initialized");
        }

        // Pool 2: ETH/WBTC
        {
            PoolKey memory key = PoolKey({
                currency0: Currency.wrap(address(0)),
                currency1: Currency.wrap(WBTC),
                fee: 3000,
                tickSpacing: 60,
                hooks: hook
            });
            pm.initialize(key, SQRT_PRICE_1_1);
            console.log("ETH/WBTC initialized");
        }

        // Pool 3: USDC/WBTC
        {
            PoolKey memory key = PoolKey({
                currency0: Currency.wrap(USDC),
                currency1: Currency.wrap(WBTC),
                fee: 3000,
                tickSpacing: 60,
                hooks: hook
            });
            pm.initialize(key, SQRT_PRICE_1_1);
            console.log("USDC/WBTC initialized");
        }

        vm.stopBroadcast();

        console.log("");
        console.log("=== SUCCESS ===");
        console.log("Hook address:", deployed);
        console.log(
            "Update frontend/hooks/useUniswapPools.ts line 8 with this address"
        );
    }
}
