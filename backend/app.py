"""
FlowState Backend API - Flask server for receiving intents from frontend
"""

import json
import os
import time
from flask import Flask, request, jsonify
from flask_cors import CORS

app = Flask(__name__)
CORS(app)  # Enable CORS for frontend

# Database file for intents
INTENTS_DB = os.path.join(os.path.dirname(__file__), "intents.json")


def load_intents():
    """Load intents from JSON database."""
    try:
        with open(INTENTS_DB, 'r') as f:
            return json.load(f)
    except (FileNotFoundError, json.JSONDecodeError):
        return []


def save_intents(intents):
    """Save intents to JSON database."""
    with open(INTENTS_DB, 'w') as f:
        json.dump(intents, f, indent=2)


@app.route('/api/intents', methods=['POST'])
def submit_intent():
    """Receive a signed intent from the frontend."""
    try:
        data = request.json
        
        # Validate required fields
        required = ['user', 'streamId', 'amount', 'minBlock', 'maxBlock', 
                    'nonce', 'isSwap', 'targetPool', 'signature']
        for field in required:
            if field not in data:
                return jsonify({'error': f'Missing required field: {field}'}), 400
        
        # Load existing intents
        intents = load_intents()
        
        # Add metadata
        data['submittedAt'] = int(time.time())
        data['executed'] = False
        data['expired'] = False
        
        # Append new intent
        intents.append(data)
        save_intents(intents)
        
        print(f"[API] Received intent: user={data['user']}, stream={data['streamId']}")
        
        return jsonify({
            'success': True,
            'message': 'Intent submitted successfully',
            'intentId': len(intents) - 1
        })
        
    except Exception as e:
        print(f"[API] Error: {e}")
        return jsonify({'error': str(e)}), 500


@app.route('/api/intents', methods=['GET'])
def list_intents():
    """List all intents (for debugging)."""
    intents = load_intents()
    return jsonify({
        'total': len(intents),
        'pending': len([i for i in intents if not i.get('executed') and not i.get('expired')]),
        'executed': len([i for i in intents if i.get('executed')]),
        'intents': intents
    })


@app.route('/api/status', methods=['GET'])
def status():
    """Health check endpoint."""
    intents = load_intents()
    return jsonify({
        'status': 'ok',
        'service': 'flowstate-relayer',
        'pendingIntents': len([i for i in intents if not i.get('executed') and not i.get('expired')])
    })


@app.route('/api/config', methods=['GET'])
def config():
    """Return contract configuration."""
    return jsonify({
        'flowstateHook': os.getenv('FLOWSTATE_HOOK_ADDRESS', '0x43af75a107BfAF92a3dFAbCD093Eb7f5651a4880'),
        'sablierFlow': os.getenv('SABLIER_FLOW_ADDRESS', '0xde489096eC9C718358c52a8BBe4ffD74857356e9'),
        'chainId': 11155111,
        'network': 'sepolia'
    })


if __name__ == '__main__':
    print("=" * 50)
    print("FlowState Relayer API")
    print("=" * 50)
    print(f"Intents DB: {INTENTS_DB}")
    print("Starting server on http://localhost:5001")
    print("=" * 50)
    
    app.run(host='0.0.0.0', port=5001, debug=True)
