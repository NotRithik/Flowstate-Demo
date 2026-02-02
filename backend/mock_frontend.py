import logging
import time

logging.basicConfig(level=logging.INFO)
logger = logging.getLogger("MockSigner")

def sign_and_submit_intents():
    logger.info("Connecting to Wallet (Mock)...")
    time.sleep(1)
    logger.info("Fetching Sablier Stream #8821...")
    time.sleep(1)
    
    # 30 day schedule
    intents = []
    current_block = 1000
    
    for i in range(5):
        min_b = current_block + (i * 100)
        max_b = min_b + 50
        logger.info(f"User signing Intent #{i}: [Block {min_b} - {max_b}] (EIP-712)")
        
        intents.append({
            "nonce": i,
            "streamId": 8821,
            "amount": 750,
            "minBlock": min_b,
            "maxBlock": max_b,
            "executed": False,
            "user": "0x123...89"
        })
        time.sleep(0.2)
        
    # Save to DB to simulate submission
    import json
    with open('backend/intents.json', 'w') as f:
        json.dump(intents, f, indent=2)
        
    logger.info("Successfully submitted 5 Intents to Relayer!")

if __name__ == "__main__":
    sign_and_submit_intents()
