# Lipila Payment Gateway (`api/lipila/`)

All Lipila payment gateway files live in this single folder:
- `LipilaAPI.php` — Mobile Money Collections, Card Collections, Collection Status, Mobile Money Disbursements, Bank Disbursements, and Disbursement Status.
- `webhook.php` — Async callback endpoint (`https://houseforrent.site/api/lipila/webhook.php`) that re-verifies every transaction directly with Lipila before crediting accounts.

## Setup in Live `config/config.php`

Add these 4 lines to your live `config/config.php`:

```php
define('PAYMENT_GATEWAY', 'lipila'); // 'lipila' = Lipila primary | 'auto' = Lipila/Lenco automatic failover | 'lenco' = Lenco only
define('LIPILA_BASE_URL', 'https://blz.lipila.io/api/v1'); // Sandbox: https://api.lipila.dev/api/v1
define('LIPILA_API_KEY', 'YOUR_LIVE_LIPILA_SECRET_KEY');
define('LIPILA_CALLBACK_URL', 'https://houseforrent.site/api/lipila/webhook.php');
```

- **Rent Savings** (`api/rent_savings_core.php`) automatically uses **Lipila** for Mobile Money deposits and payouts whenever `LIPILA_API_KEY` is configured (unless `PAYMENT_GATEWAY` is set to `'lenco'`).
- **Tenant Pro** (`api/tenant_contact_payment.php`) supports both **Lipila** and **Lenco** with automatic failover.
- For **disbursements/payouts**, whitelist your server's outbound IP (`curl -4 https://api.ipify.org`) in Lipila Dashboard → **Wallets → Security → IP Whitelisting**.
