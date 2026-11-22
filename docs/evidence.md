node --version
npm --version
docker --version
docker compose version

v24.16.0
11.13.0
Docker version 28.3.0, build 38b7060
Docker Compose version v2.38.1-desktop.1

workspace A: de17ddc0-83e5-41a1-adff-4c5805359fc6
workspace B: f4bf6a3d-0eab-4c2a-bd2a-f03dcb83fa25

## Stripe sandbox verification, 22 November 2026

Stripe redelivered an existing sandbox refund through the registered HTTPS endpoint before its payment. Activity showed it pending with zero attempts. After Stripe delivered the payment, Wake-up ran Process events, and the next scheduled Recovery run applied the refund on its first attempt.

Overview, Transactions and Activity showed the payment and partial refund. Stripe redelivered the same event and sent a second successful notification for the same refund object. Activity recorded the duplicate delivery and Transactions still contained one refund. The local verification entries were removed after the check.
