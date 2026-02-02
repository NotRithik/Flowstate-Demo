// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Hooks} from "v4-core/libraries/Hooks.sol";

/// @title HookMiner
/// @notice Utility for mining hook addresses that match required permission flags
library HookMiner {
    /// @notice Find a salt that produces a hook address with the correct permission bits
    /// @param deployer The address that will deploy the hook (CREATE2 factory)
    /// @param flags The desired hook permissions encoded as address bits
    /// @param creationCode The contract creation bytecode
    /// @param constructorArgs The encoded constructor arguments
    /// @return hookAddress The mined address that matches the flags
    /// @return salt The salt to use for CREATE2 deployment
    function find(
        address deployer,
        uint160 flags,
        bytes memory creationCode,
        bytes memory constructorArgs
    ) internal pure returns (address hookAddress, bytes32 salt) {
        bytes memory bytecode = abi.encodePacked(creationCode, constructorArgs);
        bytes32 bytecodeHash = keccak256(bytecode);

        uint256 saltNum = 0;
        while (true) {
            salt = bytes32(saltNum);
            hookAddress = computeAddress(deployer, salt, bytecodeHash);

            // Check if the address has the correct flag bits
            if (uint160(hookAddress) & Hooks.ALL_HOOK_MASK == flags) {
                return (hookAddress, salt);
            }

            saltNum++;
            // Safety limit
            require(saltNum < 1_000_000, "HookMiner: too many iterations");
        }
    }

    /// @notice Compute CREATE2 address
    function computeAddress(
        address deployer,
        bytes32 salt,
        bytes32 bytecodeHash
    ) internal pure returns (address) {
        return
            address(
                uint160(
                    uint256(
                        keccak256(
                            abi.encodePacked(
                                bytes1(0xff),
                                deployer,
                                salt,
                                bytecodeHash
                            )
                        )
                    )
                )
            );
    }
}
