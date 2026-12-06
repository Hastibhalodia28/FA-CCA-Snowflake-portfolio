-- Financial Analytics (BCB701) CCA: Snowflake analysis script
-- Hasti Bhalodia | 1BY23CB025 | R = 25
-- Basket: TATAMOTORS, DIVISLAB, PIDILITIND, DLF, LT | Crypto: ETH-USD | Benchmark: NIFTY 50
USE WAREHOUSE fa_wh;
USE DATABASE fa_db;
USE SCHEMA market;

-- Personal parameters (R = 25)
SET (s1, s2, s3, s4, s5) = ('TATAMOTORS', 'DIVISLAB', 'PIDILITIND', 'DLF', 'LT');
SET (crypto_tk, var_stock, candle_stock, rv_stock) = ('ETH_USD', 'LT', 'LT', 'LT');
SET (p_tail, z, h) = (0.05, 1.6449, 6);          -- 95% confidence (R odd), 6-day horizon
SET (m_start, m_end) = ('2024-06-01', '2024-06-30');

-- ===== Part A.3: verify the load =====
SELECT ticker, COUNT(*) AS rows_loaded, MIN(trade_date) AS first_date, MAX(trade_date) AS last_date
FROM fa_db.market.all_prices GROUP BY ticker ORDER BY ticker;

-- ===== Part B.1: data quality checks =====
SELECT ticker, COUNT(*) AS total_rows,
       COUNT(*) - COUNT(close)  AS null_close,
       COUNT(*) - COUNT(open)   AS null_open,
       COUNT(*) - COUNT(volume) AS null_volume
FROM fa_db.market.all_prices GROUP BY ticker ORDER BY ticker;

SELECT ticker, COUNT(*) - COUNT(DISTINCT trade_date) AS duplicates
FROM fa_db.market.all_prices GROUP BY ticker ORDER BY ticker;

-- ===== Part B.2: dedupe, align to the NIFTY calendar, forward-fill prices =====
CREATE OR REPLACE TABLE fa_db.market.clean_prices AS
WITH dedup AS (
  SELECT * FROM fa_db.market.all_prices
  QUALIFY ROW_NUMBER() OVER (PARTITION BY ticker, trade_date ORDER BY trade_date) = 1),
cal  AS (SELECT DISTINCT trade_date FROM dedup WHERE ticker = 'NSEI'),
tk   AS (SELECT DISTINCT ticker FROM dedup),
grid AS (SELECT tk.ticker, cal.trade_date FROM tk CROSS JOIN cal)
SELECT g.ticker, g.trade_date, d.close AS close_raw,
       LAST_VALUE(d.close) IGNORE NULLS OVER (PARTITION BY g.ticker ORDER BY g.trade_date
            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS close,
       IFF(d.close IS NULL, 1, 0) AS was_filled
FROM grid g LEFT JOIN dedup d ON d.ticker = g.ticker AND d.trade_date = g.trade_date;

-- ===== Part B.3: daily log returns =====
CREATE OR REPLACE VIEW fa_db.market.returns AS
SELECT ticker, trade_date, close,
       LN(close / LAG(close) OVER (PARTITION BY ticker ORDER BY trade_date)) AS log_ret
FROM fa_db.market.clean_prices;

SELECT ticker, COUNT(log_ret) AS valid_returns, MIN(trade_date) AS first_date, MAX(trade_date) AS last_date
FROM fa_db.market.returns GROUP BY ticker ORDER BY ticker;

-- ===== Part B.4: cleaning summary =====
WITH r AS (SELECT ticker, COUNT(*) AS rows_before, COUNT(*) - COUNT(DISTINCT trade_date) AS duplicates
           FROM fa_db.market.all_prices GROUP BY ticker),
     c AS (SELECT ticker, COUNT(*) AS rows_after, SUM(was_filled) AS gaps_filled
           FROM fa_db.market.clean_prices GROUP BY ticker),
     t AS (SELECT ticker, COUNT(log_ret) AS valid_returns FROM fa_db.market.returns GROUP BY ticker)
SELECT r.ticker, rows_before, duplicates, gaps_filled, rows_after,
       rows_before - duplicates - (rows_after - gaps_filled) AS non_nse_days_dropped, valid_returns
FROM r JOIN c ON r.ticker = c.ticker JOIN t ON r.ticker = t.ticker ORDER BY r.ticker;

-- ===== Part C: descriptive statistics =====
SELECT ticker,
       ROUND(AVG(log_ret)*100, 4)               AS mean_pct,
       ROUND(MEDIAN(log_ret)*100, 4)            AS median_pct,
       ROUND(STDDEV(log_ret)*100, 4)            AS vol_daily_pct,
       ROUND(STDDEV(log_ret)*SQRT(252)*100, 2)  AS vol_annual_pct,
       ROUND(SKEW(log_ret), 3)                  AS skewness,
       ROUND(KURTOSIS(log_ret), 3)              AS excess_kurtosis,
       ROUND(MIN(log_ret)*100, 2)               AS worst_day_pct,
       ROUND(MAX(log_ret)*100, 2)               AS best_day_pct
FROM fa_db.market.returns
WHERE log_ret IS NOT NULL AND ticker IN ($s1, $s2, $s3, $s4, $s5)
GROUP BY ticker ORDER BY vol_daily_pct DESC;

-- ===== Part D.1: correlation matrix =====
CREATE OR REPLACE VIEW fa_db.market.v_corr AS
SELECT a.ticker AS stock_1, b.ticker AS stock_2, ROUND(CORR(a.log_ret, b.log_ret), 3) AS correlation
FROM fa_db.market.returns a
JOIN fa_db.market.returns b ON a.trade_date = b.trade_date
WHERE a.ticker IN ('TATAMOTORS','DIVISLAB','PIDILITIND','DLF','LT')
  AND b.ticker IN ('TATAMOTORS','DIVISLAB','PIDILITIND','DLF','LT')
  AND a.log_ret IS NOT NULL AND b.log_ret IS NOT NULL
GROUP BY a.ticker, b.ticker;

SELECT stock_1,
       MAX(IFF(stock_2 = 'TATAMOTORS', correlation, NULL)) AS tatamotors,
       MAX(IFF(stock_2 = 'DIVISLAB',   correlation, NULL)) AS divislab,
       MAX(IFF(stock_2 = 'PIDILITIND', correlation, NULL)) AS pidilitind,
       MAX(IFF(stock_2 = 'DLF',        correlation, NULL)) AS dlf,
       MAX(IFF(stock_2 = 'LT',         correlation, NULL)) AS lt,
       ROUND(AVG(IFF(stock_1 <> stock_2, correlation, NULL)), 3) AS avg_corr_with_others
FROM fa_db.market.v_corr GROUP BY stock_1
ORDER BY ARRAY_POSITION(stock_1::VARIANT, ARRAY_CONSTRUCT('TATAMOTORS','DIVISLAB','PIDILITIND','DLF','LT'));

SELECT stock_1, stock_2, correlation
FROM fa_db.market.v_corr WHERE stock_1 < stock_2 ORDER BY correlation DESC;

-- ===== Part D.2: base-100 performance =====
CREATE OR REPLACE VIEW fa_db.market.v_norm100 AS
SELECT ticker, trade_date,
       100 * close / FIRST_VALUE(close) OVER (PARTITION BY ticker ORDER BY trade_date) AS idx100
FROM fa_db.market.clean_prices;

SELECT c.ticker,
       ROUND(MIN_BY(c.close, c.trade_date), 2) AS start_price,
       ROUND(MAX_BY(c.close, c.trade_date), 2) AS end_price,
       ROUND(MAX_BY(n.idx100, n.trade_date), 1) AS ending_index_base100,
       ROUND(MAX_BY(n.idx100, n.trade_date) - 100, 1) AS total_return_pct,
       ROUND(MAX(n.idx100), 1) AS peak_index
FROM fa_db.market.clean_prices c
JOIN fa_db.market.v_norm100 n ON c.ticker = n.ticker AND c.trade_date = n.trade_date
WHERE c.ticker IN ($s1, $s2, $s3, $s4, $s5, 'NSEI')
GROUP BY c.ticker ORDER BY ending_index_base100 DESC;

-- ===== Part D.3: candlestick data (LT, June 2024) =====
SELECT trade_date, ROUND(open, 2) AS open, ROUND(high, 2) AS high, ROUND(low, 2) AS low,
       ROUND(close, 2) AS close, volume
FROM fa_db.market.all_prices
WHERE ticker = $candle_stock AND trade_date BETWEEN $m_start AND $m_end
ORDER BY trade_date;

-- ===== Part E.1: Historical-simulation VaR (95%, Rs 10,00,000 in LT) =====
WITH q AS (
  SELECT PERCENTILE_CONT($p_tail) WITHIN GROUP (ORDER BY log_ret) AS cut
  FROM fa_db.market.returns WHERE ticker = $var_stock AND log_ret IS NOT NULL)
SELECT $var_stock AS ticker,
       ROUND(-q.cut*100, 4)                    AS hs_var_1d_pct,
       ROUND(-q.cut*1000000, 0)                AS hs_var_1d_inr,
       ROUND(-q.cut*1000000*SQRT($h), 0)       AS hs_var_6d_inr,
       ROUND(-AVG(r.log_ret)*1000000, 0)       AS expected_shortfall_1d_inr,
       COUNT(*)                                AS tail_days
FROM fa_db.market.returns r, q
WHERE r.ticker = $var_stock AND r.log_ret <= q.cut
GROUP BY q.cut;

-- ===== Part E.2: Parametric (normal) VaR =====
SELECT ticker,
       ROUND(AVG(log_ret)*100, 4)                                      AS mu_pct,
       ROUND(STDDEV(log_ret)*100, 4)                                   AS sigma_pct,
       ROUND(-(AVG(log_ret) - $z*STDDEV(log_ret))*100, 4)              AS param_var_1d_pct,
       ROUND(-(AVG(log_ret) - $z*STDDEV(log_ret))*1000000, 0)          AS param_var_1d_inr,
       ROUND(-(AVG(log_ret) - $z*STDDEV(log_ret))*1000000*SQRT($h), 0) AS param_var_6d_inr
FROM fa_db.market.returns
WHERE ticker = $var_stock AND log_ret IS NOT NULL GROUP BY ticker;

-- ===== Part E.4: credit Expected Loss (PD 1%, LGD 40%, EAD Rs 6,00,000) =====
SELECT 0.01 AS pd, 0.40 AS lgd, 600000 AS ead,
       0.01*0.40*600000              AS el_base,
       LEAST(0.01*3, 1)*0.40*600000  AS el_stressed_pd_x3;

-- ===== Part F.1: annualised return and volatility =====
SELECT ticker,
       ROUND(AVG(log_ret)*252*100, 2)          AS ann_return_pct,
       ROUND(STDDEV(log_ret)*SQRT(252)*100, 2) AS ann_vol_pct,
       ROUND(AVG(log_ret)*252 / (STDDEV(log_ret)*SQRT(252)), 2) AS return_per_risk
FROM fa_db.market.returns
WHERE log_ret IS NOT NULL AND ticker IN ($s1, $s2, $s3, $s4, $s5)
GROUP BY ticker ORDER BY ann_return_pct DESC;

-- ===== Part F.2: annualised covariance matrix =====
WITH cv AS (
  SELECT a.ticker AS stock_1, b.ticker AS stock_2, COVAR_SAMP(a.log_ret, b.log_ret)*252 AS ann_cov
  FROM fa_db.market.returns a JOIN fa_db.market.returns b ON a.trade_date = b.trade_date
  WHERE a.ticker IN ($s1, $s2, $s3, $s4, $s5) AND b.ticker IN ($s1, $s2, $s3, $s4, $s5)
  GROUP BY a.ticker, b.ticker)
SELECT stock_1,
       ROUND(MAX(IFF(stock_2 = 'TATAMOTORS', ann_cov, NULL)), 5) AS tatamotors,
       ROUND(MAX(IFF(stock_2 = 'DIVISLAB',   ann_cov, NULL)), 5) AS divislab,
       ROUND(MAX(IFF(stock_2 = 'PIDILITIND', ann_cov, NULL)), 5) AS pidilitind,
       ROUND(MAX(IFF(stock_2 = 'DLF',        ann_cov, NULL)), 5) AS dlf,
       ROUND(MAX(IFF(stock_2 = 'LT',         ann_cov, NULL)), 5) AS lt
FROM cv GROUP BY stock_1
ORDER BY ARRAY_POSITION(stock_1::VARIANT, ARRAY_CONSTRUCT('TATAMOTORS','DIVISLAB','PIDILITIND','DLF','LT'));

-- ===== Part F.4: beta against NIFTY 50 =====
CREATE OR REPLACE VIEW fa_db.market.v_beta AS
SELECT s.ticker,
       ROUND(REGR_SLOPE(s.log_ret, m.log_ret), 3) AS beta,
       ROUND(CORR(s.log_ret, m.log_ret), 3)       AS corr_with_nifty
FROM fa_db.market.returns s
JOIN fa_db.market.returns m ON s.trade_date = m.trade_date AND m.ticker = 'NSEI'
WHERE s.ticker <> 'NSEI' GROUP BY s.ticker;

SELECT ticker, beta, corr_with_nifty,
       IFF(beta > 1, 'Aggressive (beta > 1)', 'Defensive (beta < 1)') AS classification
FROM fa_db.market.v_beta WHERE ticker IN ($s1, $s2, $s3, $s4, $s5) ORDER BY beta DESC;

-- ===== Part F.5: 30-day rolling volatility (LT) =====
WITH rv AS (
  SELECT trade_date,
         COUNT(log_ret)  OVER (ORDER BY trade_date ROWS BETWEEN 29 PRECEDING AND CURRENT ROW) AS n_obs,
         STDDEV(log_ret) OVER (ORDER BY trade_date ROWS BETWEEN 29 PRECEDING AND CURRENT ROW) * SQRT(252) * 100
           AS roll_vol_30_ann_pct
  FROM fa_db.market.returns WHERE ticker = $rv_stock AND log_ret IS NOT NULL)
SELECT ROUND(MIN(roll_vol_30_ann_pct), 2) AS min_roll_vol_pct,
       ROUND(MAX(roll_vol_30_ann_pct), 2) AS max_roll_vol_pct,
       MAX_BY(trade_date, roll_vol_30_ann_pct) AS peak_date,
       MIN_BY(trade_date, roll_vol_30_ann_pct) AS calmest_date,
       ROUND(AVG(roll_vol_30_ann_pct), 2) AS avg_roll_vol_pct
FROM rv WHERE n_obs = 30;

-- ===== Part G.1: anomaly detection (|z| > 3) =====
WITH st AS (SELECT ticker, AVG(log_ret) AS m, STDDEV(log_ret) AS s
            FROM fa_db.market.returns WHERE log_ret IS NOT NULL GROUP BY ticker)
SELECT r.ticker, r.trade_date, ROUND(r.log_ret*100, 2) AS return_pct,
       ROUND((r.log_ret - x.m) / x.s, 2) AS z_score
FROM fa_db.market.returns r JOIN st x ON r.ticker = x.ticker
WHERE ABS(r.log_ret - x.m) > 3 * x.s AND r.ticker IN ($s1, $s2, $s3, $s4, $s5)
ORDER BY ABS(z_score) DESC;

WITH st AS (SELECT ticker, AVG(log_ret) AS m, STDDEV(log_ret) AS s, COUNT(log_ret) AS n
            FROM fa_db.market.returns WHERE log_ret IS NOT NULL GROUP BY ticker)
SELECT r.ticker,
       COUNT_IF(ABS(r.log_ret - x.m) > 3*x.s)                    AS outlier_days,
       COUNT_IF(r.log_ret - x.m >  3*x.s)                        AS up_days,
       COUNT_IF(r.log_ret - x.m < -3*x.s)                        AS down_days,
       ROUND(ANY_VALUE(x.n) * 0.0027, 1)                         AS expected_under_normal,
       ROUND(3*ANY_VALUE(x.s)*100, 2)                            AS threshold_pct
FROM fa_db.market.returns r JOIN st x ON r.ticker = x.ticker
WHERE r.log_ret IS NOT NULL AND r.ticker IN ($s1, $s2, $s3, $s4, $s5)
GROUP BY r.ticker ORDER BY outlier_days DESC;

-- ===== Part G.2: crypto (native 7-day series) vs NIFTY =====
WITH c AS (SELECT trade_date, LN(close / LAG(close) OVER (ORDER BY trade_date)) AS log_ret
           FROM fa_db.market.all_prices WHERE ticker = $crypto_tk)
SELECT $crypto_tk AS asset, COUNT(log_ret) AS n_days,
       ROUND(STDDEV(log_ret)*100, 3)            AS vol_daily_pct,
       ROUND(STDDEV(log_ret)*SQRT(365)*100, 2)  AS vol_annual_pct,
       ROUND(AVG(log_ret)*365*100, 2)           AS ann_return_pct,
       ROUND(SKEW(log_ret), 3)                  AS skewness,
       ROUND(KURTOSIS(log_ret), 3)              AS excess_kurtosis,
       ROUND(MIN(log_ret)*100, 2)               AS worst_day_pct,
       ROUND(MAX(log_ret)*100, 2)               AS best_day_pct,
       COUNT_IF(ABS(log_ret - (SELECT AVG(log_ret) FROM c)) > 3*(SELECT STDDEV(log_ret) FROM c)) AS days_beyond_3sd
FROM c WHERE log_ret IS NOT NULL;

SELECT 'NSEI' AS asset, COUNT(log_ret) AS n_days,
       ROUND(STDDEV(log_ret)*100, 3)            AS vol_daily_pct,
       ROUND(STDDEV(log_ret)*SQRT(252)*100, 2)  AS vol_annual_pct,
       ROUND(AVG(log_ret)*252*100, 2)           AS ann_return_pct,
       ROUND(SKEW(log_ret), 3)                  AS skewness,
       ROUND(KURTOSIS(log_ret), 3)              AS excess_kurtosis,
       ROUND(MIN(log_ret)*100, 2)               AS worst_day_pct,
       ROUND(MAX(log_ret)*100, 2)               AS best_day_pct
FROM fa_db.market.returns WHERE ticker = 'NSEI' AND log_ret IS NOT NULL;
