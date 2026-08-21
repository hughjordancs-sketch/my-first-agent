# The Disclosure Ledger

A multi-agent debate on which public officials **beyond U.S. Congress** can be
ethically tracked for a public-disclosure stock portfolio, and what a real
implementation would look like.

Process: Agent A proposed candidate groups, Agent B proposed ethical tracking
methods, each was independently critiqued and revised until stable, then A+B
combined into one plan that a Reviewer critiqued until it converged.

Full interactive write-up (process transcript + final plan):
https://claude.ai/code/artifact/1a65a3f0-91aa-4bc8-9e54-4d52ce58d103

## Summary

**Selected group**

- **Core: the federal judiciary** — Article III judges, magistrate judges,
  and bankruptcy judges. Since the 2022 Courthouse Ethics and Transparency
  Act (P.L. 117-125), they must file Periodic Transaction Reports (PTRs)
  within 45 days of any securities transaction over $1,000, published in a
  searchable AOUSC database.
- **Satellite: UK Members of Parliament** — must register new shareholdings
  (generally above £70,000, lower if plausibly influence-bearing) within 28
  days in the public Register of Members' Financial Interests.

Rejected candidates and why:

| Group | Why rejected |
|---|---|
| Federal Reserve officials | Individual-security trading was **banned** for senior officials in Feb 2022 — no forward-looking signal survives, only a closed historical case study of the pre-2022 scandal. |
| State legislators (broad) | Most states require only annual net-worth-range disclosure, not itemized transactions — not one trackable group, but ~50 different data-quality problems. |
| EU / Canadian lawmakers | Annual, categorical disclosure — same defect as most U.S. states. |
| Executive-branch appointees | Annual OGE-278 disclosure only, no transaction-level data. |

## Ethical tracking methodology

- Ingest only from the official, statutorily mandated source per group
  (AOUSC database; UK Parliament's open register data under the Open
  Parliament Licence).
- Prefer structured bulk/API access; where only page lookups exist, fetch at
  a fixed low rate, off-peak, with a descriptive User-Agent, honoring
  robots.txt, caching every document permanently.
- An established secondary aggregator may supplement ingestion only if it
  cites the same primary filings, publishes its own methodology, doesn't
  itself violate the source's terms, and that claim is independently
  checkable.
- Every derived record keeps full provenance: filer, office, filing ID,
  filing date, transaction date, amount range, source link.
- **Point-in-time discipline is non-negotiable**: every record is used by its
  *disclosure* date, never its transaction date.
- No augmentation with unrelated personal data; no framing that targets,
  shames, or insinuates misconduct absent a documented finding.
- Plain-language limitations shown to any end user: self-reported, ranged
  not exact, lagged by law, sometimes amended.
- Publishing the data and a descriptive model portfolio is in scope; selling
  personalized buy/sell recommendations for compensation is a distinct,
  regulated activity and is out of scope for this design.

## Implementation plan

**Data pipeline**: primary connectors (AOUSC + UK register) → extraction into
filer/date/asset/amount-range records → ticker resolution with a manual
review queue for ambiguous entries → data-quality gate (drop diversified
funds, blind trusts, and filers with fewer than 3 qualifying single-security
transactions in 24 months) → append-only, point-in-time ledger keyed on
filer/security/transaction date/disclosure date/source doc ID.

**Portfolio construction**: enter/exit strictly on disclosure date; weight by
disclosed amount-range midpoint, capped at 10% gross weight per filer; boost
securities disclosed by ≥2 independent filers in the same rolling window;
enforce a minimum diversification floor (15-20 concurrent names) with an
index/cash fallback sleeve for undeployed capital; judiciary as the ~80-90%
core sleeve, UK MPs as a smaller, separately-reported satellite; monthly
rebalancing offset to day 50 to catch late filings; exits triggered by a
disclosed sale or 12 months of no fresh activity.

**Backtesting**: strict point-in-time replay of the disclosure timeline
(never the trade timeline), realistic transaction costs, a true 12-18 month
out-of-sample holdout, reported on Sharpe/Sortino, turnover/cost drag, max
drawdown, and hit rate — with an explicit caveat that the judiciary regime
only dates to 2022, so backtest depth is inherently short.

**Benchmark**: a broad market index per sleeve (total-market for judiciary,
UK all-share for MPs), plus existing Congressional-trade-tracking products
for context, to test whether this universe adds distinct signal.

**Capital deployment**: given the short backtest history, launch small-size
or paper-traded for a multi-year observation window before scaling capital.

## Legal & compliance caveats

- Analyzing lawful public disclosures involves no material nonpublic
  information on the follower's side; it is still not investment advice as
  designed here.
- A live, compensated product built on personalized recommendations from
  this data would likely require investment-adviser registration
  (Investment Advisers Act of 1940 or local equivalent).
- Judges' and MPs' own trading remains governed by their respective recusal
  and conflict-of-interest rules; this design must not insinuate misconduct
  absent a documented finding.
- UK data use is bound by the Open Parliament Licence.
- Disclosure regimes change — the Fed's 2022 reversal shows a group can go
  from trackable to untrackable overnight. Which groups qualify should be
  revisited periodically.

## Sources

- [Courthouse Ethics and Transparency Act, P.L. 117-125](https://www.congress.gov/117/plaws/publ125/PLAW-117publ125.pdf)
- [Federal Reserve Investment and Trading Policy, Feb 2022](https://www.federalreserve.gov/newsevents/pressreleases/monetary20220218a.htm)
- [UK Parliament Register of Members' Financial Interests](https://www.parliament.uk/mps-lords-and-offices/standards-and-financial-interests/parliamentary-commissioner-for-standards/registers-of-interests/register-of-members-financial-interests/)
