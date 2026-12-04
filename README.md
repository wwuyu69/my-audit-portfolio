# 🛡️ Smart Contract Audit Portfolio

Hi, I'm **wuka**, an independent smart contract security researcher. This repository showcases my independent audit reports, proof-of-concepts (PoCs), and testing tools.

*Disclaimer: All audits in this repository are independent security reviews conducted for educational and portfolio purposes. This is NOT an official audit. All findings are discovered independently without accessing official audit reports. I am not liable for any use or misuse of the information provided.*

## 📁 Projects

### [01-cross-ping](./01-cross-ping)
*   **Target**: Vara <> Ethereum Cross-Chain Ping
*   **Focus**: Cross-chain messaging, access control.
*   **Summary**: Independent security review identifying access control issues and lack of replay protection.

### [02-boss-bridge](./02-boss-bridge)
*   **Target**: Cyfrin Audit Practice (Boss Bridge)
*   **Focus**: L1-L2 Bridge, Vault, Signature Replay, Arbitrary Call.
*   **Summary**: Independent audit identifying 2 Critical and 2 High severity issues. Included a zero-cost Vault draining end-to-end PoC and a comprehensive Foundry invariant test suite.
*   **Highlights**:
    *   Discovered a zero-cost minting vulnerability via `from` spoofing.
    *   Demonstrated a full Vault drain exploit chain.
    *   Authored a fix and verified it with regression tests.

## 🛠️ Tools & Templates
*   **[foundry-invariant-kit](./templates/foundry-invariant-kit)**: A reusable template for dual-track invariant testing (`_holds` for expected RED, `_poc_` for expected GREEN), ghost ledgers, and adversarial mocks.
