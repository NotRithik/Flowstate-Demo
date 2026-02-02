// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";

/// @title ISablierFlowMin
/// @notice Minimal interface for Sablier Flow to avoid dependency complexity
interface ISablierFlowMin {
    /// @notice Status enum matching Flow.Status from Sablier
    enum Status {
        PENDING,
        STREAMING_SOLVENT,
        STREAMING_INSOLVENT,
        PAUSED_SOLVENT,
        PAUSED_INSOLVENT,
        VOIDED
    }

    /// @notice Withdraws the entire withdrawable amount to the provided `to` address.
    /// @param streamId The ID of the stream to withdraw from.
    /// @param to The address receiving the withdrawn tokens.
    /// @return withdrawnAmount The amount withdrawn to the recipient.
    function withdrawMax(
        uint256 streamId,
        address to
    ) external payable returns (uint128 withdrawnAmount);

    /// @notice Withdraws a specific amount from the stream.
    /// @param streamId The ID of the stream to withdraw from.
    /// @param to The address receiving the withdrawn tokens.
    /// @param amount The amount to withdraw.
    function withdraw(
        uint256 streamId,
        address to,
        uint128 amount
    ) external payable;

    /// @notice Returns the amount that the recipient can withdraw from the stream.
    /// @param streamId The stream ID for the query.
    /// @return withdrawableAmount The amount that can be withdrawn.
    function withdrawableAmountOf(
        uint256 streamId
    ) external view returns (uint128 withdrawableAmount);

    /// @notice Calculates the minimum fee in wei required to withdraw.
    /// @param streamId The stream ID for the query.
    /// @return minFeeWei The minimum fee required.
    function calculateMinFeeWei(
        uint256 streamId
    ) external view returns (uint256 minFeeWei);

    /// @notice Retrieves the token of the stream.
    /// @param streamId The stream ID for the query.
    /// @return token The ERC-20 token contract.
    function getToken(uint256 streamId) external view returns (IERC20 token);

    /// @notice Retrieves the stream's recipient (NFT owner).
    /// @param streamId The stream ID for the query.
    /// @return recipient The recipient address.
    function getRecipient(
        uint256 streamId
    ) external view returns (address recipient);

    /// @notice Returns the stream's status.
    /// @param streamId The stream ID for the query.
    /// @return status The current status of the stream.
    function statusOf(uint256 streamId) external view returns (Status status);

    /// @notice Returns the stream's balance (deposited - withdrawn).
    /// @param streamId The stream ID for the query.
    /// @return balance The current balance.
    function getBalance(
        uint256 streamId
    ) external view returns (uint128 balance);

    /// @notice Check if operator is approved for all streams of an owner.
    /// @param owner The owner address.
    /// @param operator The operator address.
    /// @return Whether the operator is approved.
    function isApprovedForAll(
        address owner,
        address operator
    ) external view returns (bool);

    /// @notice Get approved address for a specific stream.
    /// @param streamId The stream ID.
    /// @return operator The approved operator.
    function getApproved(
        uint256 streamId
    ) external view returns (address operator);
}
