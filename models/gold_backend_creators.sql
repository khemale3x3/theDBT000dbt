{{ config(
    materialized='incremental',
    unique_key='username',
    schema='gold'
) }}

SELECT 
    INITCAP(REGEXP_REPLACE(first_name, '[0-9@_.]', '', 'g')) as first_name,
    last_name,
    country,
    primary_social_link,
    niche_primary,
    follower_count,
    impressions_visibility,
    gender,
    price_usd,
    estimated_roi,
    username,
    email,
    phone_number,
    state,
    city,   
    profile_picture,
    top_collaboration,
    niche_secondary,
    other_social_media,
    bio_data,
    age,     
    age_group,
    mention,
    hashtags,
    analyzed_date 
FROM {{ ref('silver_creators') }}

-- {% if is_incremental() %}
--   -- This ensures we only process new creators that arrived in Silver
--   -- but aren't in Gold yet, respecting your DB unique constraint.
--   WHERE username NOT IN (SELECT username FROM {{ this }})
-- {% endif %}