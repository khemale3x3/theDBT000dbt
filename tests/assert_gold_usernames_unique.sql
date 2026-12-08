select username
from {{ ref('gold_creators') }}
group by username
having count(*) > 1
