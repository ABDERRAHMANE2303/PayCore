# Benchmark data

`src/main/resources/data.sql` is the small fixture loaded automatically when
the application starts. It remains useful for manual API checks and debugging.

For larger local benchmarks, `scripts/seed-benchmark.sql` is opt in. It creates 10,000 customers, 1,000 merchants, 1,000,000 payments, and approximately 1,070,000 transactions. Data generation uses PostgreSQL `generate_series`, stable IDs, and conflict handling so reruns do not add duplicate records. It does not clear or modify the existing debug fixture.

Run it against the PayCore PostgreSQL database from the project root:

```bash
psql -h localhost -U "$DB_USER" -d paycore -v ON_ERROR_STOP=1 \
  -f scripts/seed-benchmark.sql
```

For the PostgreSQL service from `compose.yaml`, use:

```bash
docker compose exec -T db psql -U paycore -d paycore -v ON_ERROR_STOP=1 \
  < scripts/seed-benchmark.sql
```

The database schema must already exist. Start PayCore once so Hibernate creates or updates the tables, then run the script. The script is PostgreSQL-specific.

- The generated mix includes `successful` and `failed` payment attempts, `pending` payments, `partial` and `full` refunds, all supported methods and currencies, and dates spread across roughly `ten months`.
 
- Failed amounts exceed each method's processor limit. Successful and refunded payment attempts remain within those limits, and transaction fees follow the processor fee rates.
