# Checkpoint 2: Databases and storage

My notes, in simple words. The example is a food delivery app with users, restaurants and orders.

| The limit you hit | The answer | What it costs |
|---|---|---|
| Finding one row means reading everything | Index | Slower writes, more storage |
| Too many reads for one machine | Replication (copies) | Copies can be slightly old |
| Too many writes, or too much data | Sharding (splitting) | Questions across shards get hard |
| Machines can't talk to each other | Refuse, or answer with old data (CAP) | Lose availability or consistency for a while |

**How to answer any interview question:** how is the data read and written → decision → reason → cost.

## SQL vs NoSQL

There are two ways to store an order from a restaurant called Biryani House:

1. **Store each fact once.** The order holds only `restaurant_id: 9`. Showing the order needs a second lookup (a join).
2. **Copy the restaurant's name and phone into every order.** One read brings everything. This is **denormalization**.

| | Store once | Copy everywhere |
|---|---|---|
| Read one order | Two lookups | One lookup |
| Restaurant changes its phone | 1 update | One update per order |

- The number of updates depends on **how I store the data**, not on the database's name. SQL designs usually store once and document databases often copy, but both can do either.
- MongoDB can join (`$lookup`) and has transactions. SQL is still the better fit for connected data, because foreign keys, joins and transactions are its normal way of working. MongoDB has no foreign keys, so my code must protect the links.
- **Copy** data that is read often and rarely changes. Keep one original, the **source of truth**. Use copies to *show* things, and check the original before *doing* something that is hard to undo, such as taking money.

| Type | Best for | Example |
|---|---|---|
| Relational (SQL) | Connected data that must be correct | Orders, payments |
| Key-value | Get a value by its exact key | Cart, login session |
| Document | Read one whole item, items differ in shape | Restaurant menus |
| Wide-column | Latest entries per key, huge write rate | Rider locations |

## Indexing

The table is stored in **pages** (8 KB blocks in PostgreSQL). The database always reads whole pages.

| Page | Orders in it |
|---|---|
| 1 | Rahul: Biryani, Amit: Pizza |
| 2 | Zoya: Dosa, Rahul: Raita |
| 3 | Karan: Momos, Amit: Burger |

Without an index, finding Rahul's orders means opening every page. An **index** is a separate sorted list that says which page to open:

| Name | Page |
|---|---|
| Amit | 1, 3 |
| Karan | 3 |
| Rahul | 1, 2 |
| Zoya | 2 |

- **Why sorted?** So the database can jump to R instead of reading the whole list.
- **Why a tree?** A long list gets a small guide on top ("A to M here, N to Z there"), and that guide can get another guide. Guides on top of a sorted list are a **B-Tree**.
- **Insert:** 1 table write plus 1 write for each index. If an index page is full, it splits in two.
- **Delete (PostgreSQL):** the row is only marked as deleted. A cleaner called VACUUM makes the space reusable later.
- **Update (PostgreSQL):** writes a new copy of the row and marks the old one.
- An index on `name` doesn't help a search by `dish`.
- **Two columns:** for "user 42's 10 newest orders", use an index on `(user_id, created_at)`. It works like a phone book sorted by surname, then first name.

One PostgreSQL 16 test:

| | Without index | With index |
|---|---|---|
| Pages read to find one user's 10 orders in 1 million | 8,334 | 13 |
| Time | about 30 ms | under 0.1 ms |

Inserting 300,000 rows into a small test table took 0.2 s with no index and 5 s with 8 indexes.

## Replication

Keep **full copies** of the same data on several machines.

- The **leader** takes all writes. **Followers** copy them and answer reads.
- **Reads are shared, writes are repeated.** Every follower repeats every write, so replication scales reads, not writes. If the leader is full of writes, even 100 followers won't help.
- **Replication lag:** a follower can be slightly behind. Rahul changes his address, refreshes and sees the old one. Fix: send *his* reads to the leader for a few seconds after he writes.
- **Failover:** if the leader dies, a follower is promoted. The old leader must be blocked, or there will be two leaders (**split brain**).

| | Asynchronous | Synchronous |
|---|---|---|
| Leader says "saved" | At once | After a follower has it too |
| Speed | Fast | Slower |
| Leader dies | The last few writes can be lost | Confirmed writes are safe on a follower |
| Use for | Reviews | Payments |

## Sharding

Split the data so each machine holds a **different part**. Each write goes to one shard, so this scales writes and storage.

| Strategy | How | Weak spot |
|---|---|---|
| Range | Users 1 to 1 million on A, the next million on B | New, active users all land on the last shard |
| Hash | `hash(user_id) % 3` | Range questions ask every shard, and adding a shard moves most rows |
| Directory | A lookup table says where each user is | The lookup table must never go down |

- **Use both:** each shard gets its own leader and followers. Sharding alone gives no safety, because each row is on one machine. 3 shards × 3 machines = 9 machines.
- **Adding a shard:** going from 3 to 4 with `hash % N` moves about 75% of rows. Consistent hashing moves about 25%.
- **What breaks when sharding by user_id:** "all orders for a restaurant" asks every shard, joins and transactions across shards get hard, and auto-increment ids can clash.

**Hot shard:** one shard gets far more traffic than the others.

| Cause | Fix |
|---|---|
| Many busy keys land on one shard, such as sharding by date | Better key, or hashing |
| One famous key, such as a restaurant with a big sale | Cache it for reads, split the key for writes. Hashing doesn't help |

**Shard last.** Try indexes, a cache, followers and a bigger machine first.

## ACID, BASE and CAP

- **ACID** (be right, even if you wait): all or nothing, rules always hold, parallel transactions don't disturb each other, saved means saved. Use it for payments.
- **BASE** (answer now, become right soon): copies may differ for a moment. Fine for like counts.
- **CAP** is only about the time when machines are up but can't talk to each other (a **partition**). Then choose:
  - **Consistency:** refuse rather than give a wrong answer. Example: wallet payment.
  - **Availability:** answer, even if the data may be old. Example: browsing menus.
- "Pick 2 of 3" is misleading. Partitions happen whether I like it or not, so the choice is C or A, per feature, only during the partition.

## Interview lines

- **Shard 500M rows by user_id?** "First check that we need to. Then hash the user_id, so 'my orders' hits one shard. Restaurant queries break, so I'd keep a second copy organised by restaurant."
- **Read-heavy system?** "Indexes, then a cache, then read replicas. I wouldn't shard for reads alone."
- **CAP example?** "The link between two sites breaks. I refuse wallet payments but still show menus."
- **NoSQL over SQL?** "When I can name the access pattern. Rider locations are many small writes, read by rider, with no joins."
