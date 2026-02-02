# FlowState 🌊

**Trustless DCA & Liquidity Provision from Sablier Flow Streams**

FlowState is a Uniswap v4 Hook that enables automated, pre-authorized token swaps and liquidity additions using funds streamed via Sablier Flow. Users sign intents specifying future execution windows, and a relayer executes them trustlessly.

## 🏗️ Architecture

```
┌─────────────┐     ┌─────────────┐     ┌──────────────────┐
│   Frontend  │────▶│   Backend   │────▶│  FlowStateHook   │
│  (Next.js)  │     │   (Flask)   │     │   (Uniswap v4)   │
└─────────────┘     └─────────────┘     └──────────────────┘
       │                   │                     │
       │                   │                     ▼
       │                   │            ┌──────────────────┐
       │                   │            │   Sablier Flow   │
       │                   │            │   (Streaming)    │
       └───────────────────┴────────────┴──────────────────┘
                    User signs EIP-712 intents
```

## 📋 Prerequisites

- Node.js 18+
- Python 3.10+
- Foundry (for contract development)
- A wallet with Sepolia ETH

## 🚀 Quick Start

### 1. Clone & Install

```bash
git clone https://github.com/YOUR_USERNAME/flowstate---aqua0-integration.git
cd flowstate---aqua0-integration
```

### 2. Backend Setup

```bash
cd backend
pip install -r requirements.txt
cp .env.example .env  # Already pre-configured for testing!
cp intents.example.json intents.json
```

### 3. Frontend Setup

```bash
cd frontend
npm install
```

### 4. Run Everything

**Terminal 1 - Backend API:**
```bash
cd backend
python app.py
# Runs on http://localhost:5001
```

**Terminal 2 - Relayer:**
```bash
cd backend
python relayer.py
# Monitors and executes intents
```

**Terminal 3 - Frontend:**
```bash
cd frontend
npm run dev
# Runs on http://localhost:3000
```

## 🔑 Environment Variables

The `.env.example` is **pre-configured for Sepolia testing**. Key variables:

| Variable | Description |
|----------|-------------|
| `RPC_URL` | Sepolia RPC endpoint |
| `FLOWSTATE_HOOK_ADDRESS` | Deployed hook contract |
| `SABLIER_FLOW_ADDRESS` | Sablier Flow on Sepolia |
| `RELAYER_PRIVATE_KEY` | Wallet that pays gas for execution |

## 📍 Deployed Contracts (Sepolia)

| Contract | Address |
|----------|---------|
| FlowStateHook | `0xb5f4c4286c77695577f0aB434487d58969BF8880` |
| Sablier Flow | `0xde489096eC9C718358c52a8BBe4ffD74857356e9` |
| PoolManager | `0xE03A1074c86CFeDd5C142C4F04F1a1536e203543` |

## 🏊 Liquidity Pools

**ETH/USDC Pool:**
- Currency0: `0x0000000000000000000000000000000000000000` (Native ETH)
- Currency1: `0x1c7D4B196Cb0C7B01d743Fbc6116a902379C7238` (USDC)
- Fee: 3000 (0.3%)
- TickSpacing: 60

## 🧪 Testing the Flow

1. **Create a Sablier Flow stream** funding your test wallet with USDC
2. **Connect wallet** to the frontend
3. **Approve FlowState** to withdraw from your stream
4. **Configure batch execution** (e.g., 5 executions, 10 block interval)
5. **Sign intents** - you'll sign once per scheduled execution
6. **Watch the relayer** execute your intents as block windows open!

## 🔧 Verification Scripts

```bash
# View all executed strategies on-chain
cd backend
python verify_liquidity.py
```

## 📁 Project Structure

```
flowstate---aqua0-integration/
├── contracts/           # Foundry project
│   ├── src/
│   │   └── FlowStateHook.sol
│   └── script/
├── backend/             # Python relayer & API
│   ├── app.py          # Flask API
│   ├── relayer.py      # Intent executor
│   └── verify_liquidity.py
└── frontend/            # Next.js dashboard
    └── components/
```

## ⚠️ Security Notes

- This is a **testnet demo**. The shared private key is for Sepolia only.
- Never use the test private key on mainnet.
- In production, each user runs their own relayer.

## 📄 License

MIT
