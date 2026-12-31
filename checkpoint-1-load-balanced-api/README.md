# A simple load-balanced API

Three copies of one small API, with Nginx in front sharing out the requests. I load tested two ways of sharing: **round robin** and **least connections**.

## The result in short

- When all 3 servers were equally fast, both algorithms performed **the same**.
- When one server became 10 times slower, least connections handled **about 2.7 times more requests** (about 1,960 per second against 720).
- Why: round robin only counts turns. Least connections notices who is still busy.

## The idea, with a real-life example

Picture a supermarket with 3 billing counters and one person at the entrance telling each customer where to go.

| Supermarket | This project |
|---|---|
| Customer | A request |
| Billing counter | An API server (`api1`, `api2`, `api3`) |
| Person at the entrance | Nginx, the load balancer |
| "Counter 1, then 2, then 3, then 1..." | Round robin |
| "Go to the counter with the fewest people" | Least connections |

If every cashier is equally fast, both rules work well. If cashier 3 is slow, the first rule keeps sending every third customer there anyway. The second rule sees that counter 3 is still full and sends people elsewhere.

```
                          +--> api1:3000
you --> Nginx (:8080) ----+--> api2:3000
                          +--> api3:3000   (we can make this one slow)
```

**Why is this a Layer 7 load balancer?** Nginx opens the HTTP request and reads it. Here it only forwards paths that start with `/api/`. A Layer 4 balancer sees only IP addresses and ports, like a postman who reads the envelope but never the letter.

## Run it yourself

You need Docker and [hey](https://github.com/rakyll/hey) (the load testing tool). Run everything from this folder.

**1. Start with round robin**

```bash
docker compose up -d
curl http://localhost:8080/api/hello     # run it 6 times and watch "servedBy" change
```

**2. Load test it:** 60 users at once, for 10 seconds

```bash
hey -z 10s -c 60 http://localhost:8080/api/hello
```

**3. Switch to least connections and test again**

```bash
LB_ALGO=least-connections docker compose up -d
hey -z 10s -c 60 http://localhost:8080/api/hello
```

**4. Make server 3 slow, then compare both.** This is where it gets interesting.

```bash
API3_DELAY_MS=200 LB_ALGO=round-robin docker compose up -d
hey -z 10s -c 60 http://localhost:8080/api/hello

API3_DELAY_MS=200 LB_ALGO=least-connections docker compose up -d
hey -z 10s -c 60 http://localhost:8080/api/hello
```

To see how many requests each server handled, open `localhost:3001/stats`, `localhost:3002/stats` and `localhost:3003/stats`.

**Run every test in one go** (about a minute): `bash run-experiment.sh`. **Stop everything:** `docker compose down`.

These commands are for Mac, Linux, WSL or Git Bash. In PowerShell, set variables first, such as `$env:LB_ALGO="least-connections"`, and use `curl.exe`.

## What I observed

Setup: 60 users at once, each sending its next request as soon as the last one is answered. Each number is the middle of 3 runs of 4 seconds, on one 4-core Linux machine. No request failed. Every run is in [results/summary.csv](results/summary.csv).

### Test A: all servers equally fast (20 ms each)

| | Round robin | Least connections |
|---|---|---|
| Requests per second | 2,860 | 2,835 |
| Average wait | 20.9 ms | 21.1 ms |
| Share per server | 33% / 33% / 33% | 33% / 33% / 33% |

**No real difference.** The 1% gap is smaller than the gap between repeat runs. Equal servers finish at the same pace, so "whose turn is it?" and "who is least busy?" give almost the same answer.

### Test B: server 3 is slow (200 ms, the others 20 ms)

| | Round robin | Least connections |
|---|---|---|
| Requests per second | 721 | 1,966 |
| Average wait | 80.9 ms | 30.3 ms |
| Slowest 1% waited at least | 203 ms | 203 ms |
| Share per server | 33% / 33% / 33% | 47.5% / 47.5% / 5% |

**Least connections did about 2.7 times more work with the same servers.**

## Why it happened

**Round robin: the slow server holds everyone back.** One request in three goes to the 200 ms server. The average wait is therefore about (20 + 20 + 200) / 3 = 80 ms, and I measured 80.9 ms. Each user must wait for an answer before asking again, so slow answers also mean fewer requests: 60 users / 0.081 seconds is about 740 per second, close to the 721 measured.

**Least connections: the slow server slows its own supply.** Nginx keeps the number of *unfinished* requests level, at about 20 per server.

- A fast server clears its 20 in about 21 ms, so it handles about 950 per second.
- The slow server clears its 20 in about 201 ms, so it handles about 100 per second.
- Total: 950 + 950 + 100 = about 2,000 per second. I measured 1,966.

Nobody told Nginx that server 3 was slow. Its unfinished requests piled up, and that was the signal.

**What it did not fix:** the slowest 1% still waited about 200 ms. Least connections sends *fewer* requests to the slow server, not zero, and each of those is still slow. The real fix for those users is to repair or remove the server.

## Extra test: what if a server dies?

I stopped `api2` in the middle of an 8 second load test. All 22,848 requests still succeeded. Nginx saw the connection break, retried those requests on another server, and skipped `api2` for the next 10 seconds before trying it again.

This retry is safe because reading data twice does no harm. By default Nginx will not resend a `POST` that already reached a server, because that could, for example, charge a customer twice.

## How to say it in an interview

> **"How does a load balancer decide which server to send a request to?"**
>
> "It depends on whether the requests and servers are alike. If they are, I'd use round robin: it's simple and spreads load evenly. If some requests or servers are slower, I'd use least connections, because unfinished requests are a live sign of how busy a server is. I tested this with three servers. With equal servers there was no difference. With one server ten times slower, least connections gave about 2.7 times the throughput. It didn't fix the slowest 1%, though, so I'd still want health checks to remove a bad server."

Likely follow-up questions:

- **When can least connections go wrong?** When a broken server returns errors instantly. It always looks free, so it attracts *more* traffic. Health checks guard against this.
- **What if you need the same user to reach the same server?** Neither algorithm promises that. Use consistent hashing, for example when each server holds its own cache.
- **Isn't Nginx now a single point of failure?** Yes. In production you would run at least two load balancers, or use a managed one from a cloud provider.

## Limits of this test

- The work is a timer, not real CPU or database work. A real overloaded server would get slower as more requests arrive, and this one does not.
- Everything ran on one machine, so there was almost no network delay.

## What each file does

| File | Purpose |
|---|---|
| `server.js` | The API. One file, run three times. |
| `nginx/round-robin.conf`, `nginx/least-connections.conf` | The two setups. The line that matters is `least_conn;`. |
| `docker-compose.yml` | Starts the 3 servers and Nginx. |
| `run-experiment.sh` | Runs all the tests and saves the numbers. |
| `results/` | The raw output from my runs. |
