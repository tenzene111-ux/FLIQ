# FLIQ OPPORTUNITY

A marketplace for brand collaborations, creative projects and skill-based
services, with creator matching, applications, chats, contracts paid by
milestone, commission tracking, disputes and fraud checks. The AWS API owns
`/api/opportunity`; the website answers the same routes through the shared
handlers (`src/lib/opportunity.ts`, `src/lib/opportunity-handlers.ts`).
Nothing is seeded: the marketplace starts empty and every number shown comes
from real ledger entries.

## Data (migration 20261221140000_fliq_opportunity)

Opportunity (kind brand | project | service), OpportunityApplication,
MarketProfile ("open to opportunities"), Contract, ContractMilestone,
ContractDispute, ContractEvent (history log), MarketFlag. RLS on for all.

## Money

- Paid in FLIQ coins only. The client funds each milestone before work starts;
  the coins are held (ledger `deal_escrow`).
- Approving pays the creator in diamonds: coins minus FLIQ's commission
  (`deal_payment`). Commission is `OPPORTUNITY_COMMISSION_PCT` (default 10,
  chosen by the owner on 21 Dec 2026), rounded up in FLIQ's favour.
- A refund returns the coins to the client (`deal_refund`). A split pays part
  and refunds the rest.
- A delivered milestone with no answer for 7 days is paid automatically (API
  60 s timer). Offers nobody answers for 14 days expire.
- A contract can't be cancelled while coins are held.

## Matching

Only people with "Open to opportunities" on are matched. Score: verified
skills from FLIQ PROOF, shared skills, category, and (when an OpenAI key is
set and under the monthly AI cap) embedding similarity. Every match says why.

## Fraud prevention

- Listings asking for fees, gift cards, crypto, payment off FLIQ, or showing
  phone numbers or emails are held for the team. So are paid listings from
  accounts under 3 days old.
- Applications with those signals show a warning to the owner and add a flag.
- 3 reports hold a listing. Losing 3 disputes holds all of a person's listings.
- Rate limits: 10 listings and 40 applications a day, plus per-minute limits.

## Disputes

Either side can dispute a funded or delivered milestone; coins stay held. The
team decides under Admin → Marketplace: pay the creator, refund the client, or
split. Both sides are told, and the decision is logged in the contract history.

## App

Create → Opportunities, Settings → Opportunities & deals, listing chips on
profiles, notifications (`[o:CODE]` listing, `[k:CODE]` contract), and links
`fliqapp.app/o/CODE` (Android App Link + website preview page).

## Checks

`scripts/test/opportunity-check.mjs` (87 checks, run in CI against the website
and the API) and `mobile/test/features/opportunity/opportunity_test.dart`.
