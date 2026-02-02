"""
FlowState Relayer - Backend service for executing pre-signed DCA intents
"""

import time
import json
import logging
import os
from web3 import Web3
from eth_account import Account

# Configuration
RPC_URL = os.getenv("RPC_URL", "https://ethereum-sepolia-rpc.publicnode.com")
FLOWSTATE_HOOK_ADDRESS = os.getenv("FLOWSTATE_HOOK_ADDRESS", "0xb5f4c4286c77695577f0aB434487d58969BF8880")
SABLIER_FLOW_ADDRESS = os.getenv("SABLIER_FLOW_ADDRESS", "0xde489096eC9C718358c52a8BBe4ffD74857356e9")
PRIVATE_KEY = os.getenv("RELAYER_PRIVATE_KEY", "")

# Database
INTENTS_DB = os.path.join(os.path.dirname(__file__), "intents.json")

logging.basicConfig(level=logging.INFO, format='%(asctime)s - %(name)s - %(levelname)s - %(message)s')
logger = logging.getLogger("FlowStateRelayer")

# Minimal ABI for FlowStateHook.executeStrategy
FLOWSTATE_HOOK_ABI = [
    {
        "inputs": [
            {
                "components": [
                    {"name": "user", "type": "address"},
                    {"name": "streamId", "type": "uint256"},
                    {"name": "amount", "type": "uint128"},
                    {"name": "minBlock", "type": "uint256"},
                    {"name": "maxBlock", "type": "uint256"},
                    {"name": "nonce", "type": "uint256"},
                    {"name": "isSwap", "type": "bool"},
                    {
                        "name": "targetPool",
                        "type": "tuple",
                        "components": [
                            {"name": "currency0", "type": "address"},
                            {"name": "currency1", "type": "address"},
                            {"name": "fee", "type": "uint24"},
                            {"name": "tickSpacing", "type": "int24"},
                            {"name": "hooks", "type": "address"}
                        ]
                    }
                ],
                "name": "intent",
                "type": "tuple"
            },
            {"name": "signature", "type": "bytes"}
        ],
        "name": "executeStrategy",
        "outputs": [],
        "stateMutability": "payable",
        "type": "function"
    }
]

# Minimal ABI for Sablier Flow fee calculation
SABLIER_FLOW_ABI = [
    {
        "inputs": [{"name": "streamId", "type": "uint256"}],
        "name": "calculateMinFeeWei",
        "outputs": [{"name": "minFeeWei", "type": "uint256"}],
        "stateMutability": "view",
        "type": "function"
    },
    {
        "inputs": [{"name": "streamId", "type": "uint256"}],
        "name": "withdrawableAmountOf",
        "outputs": [{"name": "withdrawableAmount", "type": "uint128"}],
        "stateMutability": "view",
        "type": "function"
    }
]


def load_intents():
    """Load pending intents from the JSON database."""
    try:
        with open(INTENTS_DB, 'r') as f:
            return json.load(f)
    except (FileNotFoundError, json.JSONDecodeError):
        return []


def save_intents(intents):
    """Save intents to the JSON database."""
    with open(INTENTS_DB, 'w') as f:
        json.dump(intents, f, indent=2)


def calculate_sablier_fee(w3, stream_id):
    """Calculate the minimum fee required for Sablier withdrawal."""
    sablier_contract = w3.eth.contract(
        address=Web3.to_checksum_address(SABLIER_FLOW_ADDRESS),
        abi=SABLIER_FLOW_ABI
    )
    try:
        fee_wei = sablier_contract.functions.calculateMinFeeWei(stream_id).call()
        return fee_wei
    except Exception as e:
        logger.error(f"Failed to calculate Sablier fee: {e}")
        return 0


def check_withdrawable_amount(w3, stream_id):
    """Check how much is available to withdraw from the stream."""
    sablier_contract = w3.eth.contract(
        address=Web3.to_checksum_address(SABLIER_FLOW_ADDRESS),
        abi=SABLIER_FLOW_ABI
    )
    try:
        amount = sablier_contract.functions.withdrawableAmountOf(stream_id).call()
        return amount
    except Exception as e:
        logger.error(f"Failed to check withdrawable amount: {e}")
        return 0


def build_intent_tuple(intent):
    """Convert JSON intent to contract tuple format."""
    return (
        Web3.to_checksum_address(intent['user']),
        int(intent['streamId']),
        int(intent.get('amount', 0)),
        int(intent['minBlock']),
        int(intent['maxBlock']),
        int(intent['nonce']),
        bool(intent.get('isSwap', True)),
        (
            Web3.to_checksum_address(intent['targetPool']['currency0']),
            Web3.to_checksum_address(intent['targetPool']['currency1']),
            int(intent['targetPool']['fee']),
            int(intent['targetPool']['tickSpacing']),
            Web3.to_checksum_address(intent['targetPool']['hooks'])
        )
    )


def execute_intent(w3, contract, intent, account):
    """Execute a single intent on-chain."""
    stream_id = int(intent['streamId'])
    
    # 1. Check if there's anything to withdraw
    withdrawable = check_withdrawable_amount(w3, stream_id)
    if withdrawable == 0:
        logger.warning(f"No withdrawable amount for stream {stream_id}")
        return False, "No withdrawable amount"
    
    # 2. Calculate required Sablier fee
    fee_wei = calculate_sablier_fee(w3, stream_id)
    logger.info(f"Sablier fee for stream {stream_id}: {Web3.from_wei(fee_wei, 'ether')} ETH")
    
    # 3. Check relayer has enough ETH
    relayer_balance = w3.eth.get_balance(account.address)
    gas_estimate = 500_000  # Conservative gas estimate
    gas_price = w3.eth.gas_price
    total_required = fee_wei + (gas_estimate * gas_price)
    
    if relayer_balance < total_required:
        logger.error(f"Insufficient relayer balance. Need {Web3.from_wei(total_required, 'ether')} ETH")
        return False, "Insufficient relayer balance"
    
    # 4. Build and send transaction
    intent_tuple = build_intent_tuple(intent)
    signature = bytes.fromhex(intent['signature'].replace('0x', ''))
    
    logger.info(f"Intent tuple: {intent_tuple}")
    logger.info(f"Signature length: {len(signature)} bytes")
    
    try:
        # 4a. First try a call to get specific revert reason
        try:
            contract.functions.executeStrategy(
                intent_tuple,
                signature
            ).call({
                'from': account.address,
                'value': fee_wei
            })
            logger.info("Call simulation passed!")
        except Exception as call_error:
            logger.error(f"Call simulation failed: {call_error}")
            # Extract revert reason if available
            if hasattr(call_error, 'message'):
                logger.error(f"Revert message: {call_error.message}")
            return False, f"Simulation failed: {call_error}"
        
        tx = contract.functions.executeStrategy(
            intent_tuple,
            signature
        ).build_transaction({
            'from': account.address,
            'value': fee_wei,
            'gas': gas_estimate,
            'gasPrice': int(gas_price * 1.25), # 25% bump for speed
            'nonce': w3.eth.get_transaction_count(account.address),
            'chainId': w3.eth.chain_id
        })
        
        signed_tx = account.sign_transaction(tx)
        tx_hash = w3.eth.send_raw_transaction(signed_tx.raw_transaction)
        
        logger.info(f"Transaction sent: {tx_hash.hex()}")
        
        # Wait for confirmation
        receipt = w3.eth.wait_for_transaction_receipt(tx_hash, timeout=120)
        
        if receipt['status'] == 1:
            logger.info(f"Transaction confirmed in block {receipt['blockNumber']}")
            return True, tx_hash.hex()
        else:
            logger.error("Transaction reverted")
            return False, "Transaction reverted"
            
    except Exception as e:
        logger.error(f"Transaction failed: {e}")
        return False, str(e)


def check_and_execute():
    """Main loop: check pending intents and execute valid ones."""
    w3 = Web3(Web3.HTTPProvider(RPC_URL))
    
    if not w3.is_connected():
        logger.error("Failed to connect to RPC")
        return
    
    current_block = w3.eth.block_number
    logger.info(f"Checking intents at block {current_block}")
    
    # Load account
    account = Account.from_key(PRIVATE_KEY)
    logger.info(f"Relayer address: {account.address}")
    
    # Load contract
    contract = w3.eth.contract(
        address=Web3.to_checksum_address(FLOWSTATE_HOOK_ADDRESS),
        abi=FLOWSTATE_HOOK_ABI
    )
    
    # Load and process intents
    intents = load_intents()
    pending = [i for i in intents if not i.get('executed') and not i.get('expired')]
    # Sort by minBlock to ensure sequential execution
    pending.sort(key=lambda x: int(x['minBlock']))
    
    for intent in pending:
        min_b = int(intent['minBlock'])
        max_b = int(intent['maxBlock'])
        
        if min_b <= current_block <= max_b:
            logger.info(f"Executing intent {intent['nonce']} for stream {intent['streamId']}")
            
            success, result = execute_intent(w3, contract, intent, account)
            
            if success:
                intent['executed'] = True
                intent['txHash'] = result
                intent['executedAtBlock'] = current_block
            else:
                intent['lastError'] = result
                intent['retryCount'] = intent.get('retryCount', 0) + 1
                
                # Mark as failed after 3 retries
                if intent['retryCount'] >= 3:
                    intent['failed'] = True
                    
        elif current_block > max_b:
            logger.warning(f"Intent {intent['nonce']} expired!")
            intent['expired'] = True
    
    save_intents(intents)


def main():
    """Entry point for the relayer service."""
    logger.info("FlowState Relayer starting...")
    
    while True:
        try:
            check_and_execute()
        except Exception as e:
            logger.error(f"Error in main loop: {e}")
        
        # Sleep for ~1 block time
        time.sleep(12)


if __name__ == "__main__":
    main()
