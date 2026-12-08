select username, follower_count, price_usd
from {{ ref('gold_creators') }}
where follower_count < 0 or price_usd < 0
