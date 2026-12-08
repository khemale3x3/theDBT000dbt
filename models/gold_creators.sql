{{ config(
    materialized='incremental',
    unique_key='username',
    schema='gold'
) }}

SELECT 
    initcap(replace(coalesce(first_name,'')||' '||coalesce(last_name,''),'@','')) as full_name,
    state,
    country,
    primary_social_link as instagram_url,
    niche_primary as niche,
    follower_count::int as followers,
    username,
    CASE
        WHEN gender = 'm' THEN 'Male'
        ELSE 'Female'
    END as gender
FROM {{ ref('silver_creators') }}

-- {% if is_incremental() %}
--   -- This updates existing creator stats or adds new ones
--   WHERE username NOT IN (SELECT username FROM {{ this }})
-- {% endif %}