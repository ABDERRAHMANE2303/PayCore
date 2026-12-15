-- Opt-in PostgreSQL benchmark fixture. This file is deliberately outside
-- src/main/resources so Spring Boot does not execute it on application startup.
--
-- Creates 10,000 customers, 1,000 merchants, 1,000,000 payments, and about 1,070,000 transactions (payment attempts plus refund records).
-- Stable IDs and ON CONFLICT make reruns safe. Existing rows with those IDs are left unchanged.

BEGIN;

INSERT INTO customer (id, name, status, created_at)
SELECT md5('paycore-benchmark-customer-' || n)::uuid,
       'Benchmark Customer ' || lpad(n::text, 5, '0'),
       CASE WHEN n % 20 = 0 THEN 'INACTIVE' ELSE 'ACTIVE' END,
       timestamp '2025-12-15 00:00:00' + (n % 365) * interval '1 day'
FROM generate_series(1, 10000) AS series(n)
ON CONFLICT (id) DO NOTHING;

INSERT INTO merchant (id, name, category, status, created_at)
SELECT md5('paycore-benchmark-merchant-' || n)::uuid,
       'Benchmark Merchant ' || lpad(n::text, 4, '0'),
       CASE n % 5
           WHEN 0 THEN 'ECOMMERCE'
           WHEN 1 THEN 'RESTAURANT'
           WHEN 2 THEN 'SERVICES'
           WHEN 3 THEN 'TRANSPORT'
           ELSE 'OTHER'
       END,
       CASE WHEN n % 50 = 0 THEN 'INACTIVE' ELSE 'ACTIVE' END,
       timestamp '2025-12-15 00:00:00' + (n % 365) * interval '1 day'
FROM generate_series(1, 1000) AS series(n)
ON CONFLICT (id) DO NOTHING;

-- Materialize generated values once so payment and transaction rows agree.
CREATE TEMPORARY TABLE benchmark_payment_seed ON COMMIT DROP AS
WITH numbered AS (
    SELECT n,
           n % 10000 AS bucket,
           CASE n % 3
               WHEN 0 THEN 'CARD'
               WHEN 1 THEN 'BANK_TRANSFER'
               ELSE 'WALLET'
           END AS method,
           md5('paycore-benchmark-customer-' || (1 + n % 10000))::uuid AS customer_id,
           md5('paycore-benchmark-merchant-' || (1 + n % 1000))::uuid AS merchant_id,
           timestamp '2025-12-15 00:00:00'
               + (n % 300) * interval '1 day'
               + (n % 86400) * interval '1 second' AS created_at
    FROM generate_series(1, 1000000) AS series(n)
), classified AS (
    SELECT *,
           CASE
               WHEN bucket < 7200 THEN 'SUCCESS'
               WHEN bucket < 9100 THEN 'FAILED'
               WHEN bucket < 9600 THEN 'PARTIALLY_REFUNDED'
               WHEN bucket < 9900 THEN 'REFUNDED'
               ELSE 'PENDING'
           END AS status,
           CASE
               WHEN bucket >= 7200 AND bucket < 9100 THEN
                   CASE method
                       WHEN 'CARD' THEN 20000.01 + (n % 100000) / 100.0
                       WHEN 'BANK_TRANSFER' THEN 100000.01 + (n % 100000) / 100.0
                       ELSE 5000.01 + (n % 100000) / 100.0
                   END
               ELSE CASE method
                   WHEN 'CARD' THEN 100.00 + (n % 1990000) / 100.0
                   WHEN 'BANK_TRANSFER' THEN 100.00 + (n % 9980000) / 100.0
                   ELSE 10.00 + (n % 499000) / 100.0
               END
           END AS amount
    FROM numbered
)
SELECT n,
       md5('paycore-benchmark-payment-' || n)::uuid AS id,
       customer_id,
       merchant_id,
       amount::numeric AS amount,
       CASE n % 3 WHEN 0 THEN 'MAD' WHEN 1 THEN 'EUR' ELSE 'USD' END AS currency,
       method,
       status,
       CASE
           WHEN status = 'PARTIALLY_REFUNDED' THEN round(amount * 0.35, 2)
           WHEN status = 'REFUNDED' THEN amount
           ELSE 0::numeric
       END AS refund_amount,
       created_at,
       CASE WHEN status = 'PENDING' THEN NULL
            ELSE created_at + (1 + n % 8) * interval '1 second'
       END AS processed_at,
       CASE WHEN status IN ('PARTIALLY_REFUNDED', 'REFUNDED')
            THEN created_at + (1 + n % 8) * interval '1 second'
                 + (1 + n % 30) * interval '1 day'
            ELSE NULL
       END AS refunded_at
FROM classified;

INSERT INTO payment (
    id, customer_id, merchant_id, amount, refund_amount, currency, method,
    status, created_at, processed_at, refunded_at
)
SELECT id, customer_id, merchant_id, amount, refund_amount, currency, method,
       status, created_at, processed_at, refunded_at
FROM benchmark_payment_seed
ON CONFLICT (id) DO NOTHING;

-- Completed attempts get a PAYMENT transaction; PENDING payments do not.
INSERT INTO "transaction" (id, payment_id, type, amount, fee, status, created_at)
SELECT md5('paycore-benchmark-payment-transaction-' || n)::uuid,
       id,
       'PAYMENT',
       amount,
       CASE WHEN status = 'FAILED' THEN 0::numeric
            WHEN method = 'CARD' THEN amount * 0.02
            WHEN method = 'BANK_TRANSFER' THEN amount * 0.01
            ELSE amount * 0.005
       END,
       CASE WHEN status = 'FAILED' THEN 'FAILED' ELSE 'SUCCESS' END,
       processed_at
FROM benchmark_payment_seed
WHERE status <> 'PENDING'
ON CONFLICT (id) DO NOTHING;

-- Refund transactions reflect the payment's aggregate refund amount.
INSERT INTO "transaction" (id, payment_id, type, amount, fee, status, created_at)
SELECT md5('paycore-benchmark-refund-transaction-' || n)::uuid,
       id,
       'REFUND',
       refund_amount,
       0::numeric,
       'SUCCESS',
       refunded_at
FROM benchmark_payment_seed
WHERE status IN ('PARTIALLY_REFUNDED', 'REFUNDED')
ON CONFLICT (id) DO NOTHING;

COMMIT;
