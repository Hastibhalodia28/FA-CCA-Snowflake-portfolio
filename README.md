# Analysing an Equity Portfolio in Snowflake

Financial Analytics (BCB701) CCA mini-project, BMS Institute of Technology and Management.

**Hasti Bhalodia** | USN 1BY23CB025 | R = 25 | Guide: Dr Geetha Rani Kadava

Three years of daily prices (1 Nov 2022 to 31 Oct 2025) for a five-stock NSE basket, Ethereum and the NIFTY 50 are loaded into Snowflake, cleaned and analysed in SQL. Python (Google Colab) handles the download, the portfolio simulation and the charts.

## Assignment (derived from R = 25)

| Item | Value |
|---|---|
| Stocks | TATAMOTORS, DIVISLAB, PIDILITIND, DLF, LT |
| Crypto | ETH-USD |
| Benchmark | NIFTY 50 (^NSEI) |
| Risk-free rate | 6.5% |
| VaR | 95%, 6-day horizon, ₹10,00,000 in LT |
| Max weight per stock | 30% |
| Credit scenario | PD 1%, LGD 40%, EAD ₹6,00,000 |

## Repository contents

| Path | What it is |
|---|---|
| `sql/FA_CCA_Hasti_R25_analysis.sql` | Snowflake worksheet: load checks, cleaning, log returns and every analysis query (Parts A to G) |
| `notebook/FA_CCA_Hasti_1BY23CB025_R25.ipynb` | Colab notebook: assignment from R, yfinance download, Tata Motors demerger fix, portfolio simulation and all charts |
| `data/all_prices.csv` | Raw daily OHLCV data, 5,548 rows across 7 instruments |
| `report/FA_CCA_Hasti_1BY23CB025_Report.pdf` | Final report |

## How to reproduce

1. Open the notebook in Google Colab and run the first two cells. They compute the basket from R = 25, download the data from Yahoo Finance and write `all_prices.csv`.
2. In a Snowflake trial account, create the FA_WH warehouse, FA_DB database, MARKET schema and ALL_PRICES table (setup SQL in Section 3, A.2 of the report).
3. Load `all_prices.csv` into `FA_DB.MARKET.ALL_PRICES`.
4. Run the rest of the SQL file one statement at a time. Each block is labelled with the report section it feeds.
5. Run the remaining notebook cells for the portfolio simulation and the charts.

## Key results

- DLF is the riskiest stock (30.6% annual volatility, beta 1.60). PIDILITIND is the calmest (19.0%, beta 0.50).
- DIVISLAB is the best diversifier, with an average correlation of 0.17 to the other four.
- 1-day 95% Historical VaR on ₹10,00,000 in LT is ₹19,217 (₹47,071 over 6 days). Parametric VaR is ₹23,386.
- Minimum-variance portfolio: 15.71% return at 14.90% risk. Maximum-Sharpe portfolio: 21.56% return at 18.69% risk, Sharpe 0.81.
- Credit Expected Loss is ₹2,400, rising to ₹7,200 when PD is tripled.

## Data note

Tata Motors demerged its commercial-vehicle business with a record date of 14 October 2025 and now trades as TMPV. Yahoo's history for TMPV.NS showed an unadjusted 51% drop on that date, so all earlier prices were scaled by 0.6054 before loading. Details are in Section 4 of the report.
