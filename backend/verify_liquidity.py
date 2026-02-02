import time
import json
import os
from web3 import Web3
from datetime import datetime

# Configuration
RPC_URL = os.getenv("RPC_URL", "https://ethereum-sepolia-rpc.publicnode.com")
FLOWSTATE_HOOK_ADDRESS = os.getenv("FLOWSTATE_HOOK_ADDRESS", "0xb5f4c4286c77695577f0aB434487d58969BF8880")

# ABI for Event
FLOWSTATE_HOOK_ABI = [
    {
        "anonymous": False,
        "inputs": [
            {"indexed": True, "internalType": "address", "name": "user", "type": "address"},
            {"indexed": True, "internalType": "uint256", "name": "streamId", "type": "uint256"},
            {"indexed": False, "internalType": "uint128", "name": "amount", "type": "uint128"},
            {"indexed": False, "internalType": "bool", "name": "isSwap", "type": "bool"},
            {"indexed": False, "internalType": "bytes32", "name": "intentHash", "type": "bytes32"}
        ],
        "name": "StrategyExecuted",
        "type": "event"
    }
]

# ABI for Sablier (Minimal) - Updated with getToken
SABLIER_ABI = [
    {
        "inputs": [{"internalType": "uint256", "name": "streamId", "type": "uint256"}],
        "name": "getToken",
        "outputs": [{"internalType": "contract IERC20", "name": "token", "type": "address"}],
        "stateMutability": "view",
        "type": "function"
    }
]

# ABI for ERC20
ERC20_ABI = [
    {"inputs": [], "name": "symbol", "outputs": [{"internalType": "string", "name": "", "type": "string"}], "stateMutability": "view", "type": "function"},
    {"inputs": [], "name": "decimals", "outputs": [{"internalType": "uint8", "name": "", "type": "uint8"}], "stateMutability": "view", "type": "function"}
]

SABLIER_ADDRESS = os.getenv("SABLIER_FLOW_ADDRESS", "0xde489096eC9C718358c52a8BBe4ffD74857356e9")

def main():
    w3 = Web3(Web3.HTTPProvider(RPC_URL))
    if not w3.is_connected():
        print("Failed to connect to RPC")
        return

    print(f"Connected to Sepolia at block {w3.eth.block_number}")
    print(f"Querying events for Hook: {FLOWSTATE_HOOK_ADDRESS}...")
    
    contract = w3.eth.contract(address=Web3.to_checksum_address(FLOWSTATE_HOOK_ADDRESS), abi=FLOWSTATE_HOOK_ABI)
    sablier = w3.eth.contract(address=Web3.to_checksum_address(SABLIER_ADDRESS), abi=SABLIER_ABI) # Use updated ABI

    start_block = 10150000
    # Use explicit get_logs to avoid 'filter not found' errors on public RPCs
    events = contract.events.StrategyExecuted.get_logs(from_block=start_block)

    print(f"\nFound {len(events)} Strategy Executions:\n")
    print(f"{'Block':<10} | {'Time':<20} | {'Type':<10} | {'StreamID':<8} | {'Amount':<20} | {'Token':<8} | {'User':<42}")
    print("-" * 130)

    # Cache for token info
    tokens = {} # streamId -> {symbol, decimals}

    for event in events:
        block_number = event['blockNumber']
        args = event['args']
        stream_id = args['streamId']
        
        # Get timestamp
        block = w3.eth.get_block(block_number)
        timestamp = datetime.fromtimestamp(block['timestamp']).strftime('%Y-%m-%d %H:%M:%S')
        
        strategy_type = "SWAP" if args['isSwap'] else "LIQUIDITY"
        
        # Identify Token
        if stream_id not in tokens:
            try:
                # Use simplified getToken call
                token_address = sablier.functions.getToken(stream_id).call()
                
                token_contract = w3.eth.contract(address=token_address, abi=ERC20_ABI)
                symbol = token_contract.functions.symbol().call()
                decimals = token_contract.functions.decimals().call()
                
                tokens[stream_id] = {'symbol': symbol, 'decimals': decimals}
            except Exception as e:
                # print(f"Error fetching token: {e}")
                tokens[stream_id] = {'symbol': 'UNKNOWN', 'decimals': 18}
        
        token_info = tokens[stream_id]
        fmt_amount = args['amount'] / (10 ** token_info['decimals'])
        
        print(f"{block_number:<10} | {timestamp:<20} | {strategy_type:<10} | {stream_id:<8} | {fmt_amount:<20.6f} | {token_info['symbol']:<8} | {args['user']}")

if __name__ == "__main__":
    main()
