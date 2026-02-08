# ⚡ FlashLoan — Minimal Flash Loan Pool

> Deposit liquidity, earn fees. Borrowers get uncollateralized loans repaid in the same transaction.

## Features

- **Flash Loans** — borrow any amount, repay + 0.09% fee in same tx
- **Liquidity Pool** — deposit/withdraw ERC20 tokens
- **Reentrancy Guard** — custom nonReentrant on flash loans
- **Fee Collection** — owner collects accumulated fees
- **Multi-token** — support any ERC20 token

## Stats

- ✅ **31/31 tests passing**
- ✅ **100% line/statement/function coverage, 90% branch**
- ✅ Reentrancy-protected (custom guard)
- ✅ Tested: good borrower, bad borrower, partial repay, reentrant attack

## Tech Stack

- Solidity 0.8.20, Foundry, zero dependencies

## License

MIT

## Deployment

- **Celo Sepolia**: `0x263ae58fbFF7A2a141b6Bedde426704f3B5f517B`
