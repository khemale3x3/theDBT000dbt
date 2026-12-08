{{ config(
    materialized='incremental',
    unique_key='username',
    schema='silver'
) }}

WITH ranked_creators AS (
    SELECT 
        ia.first_name,
        ia.last_name,
        cmm.country,
        ia.primary_social_link,
        ia.niche_primary,
        ia.follower_count,
        ia.impressions_visibility,
        cmm.gender,
        ia.price_usd,
        ia.estimated_roi,
        ia.username,
        cmm.email,
        ia.phone_number,
        cmm.state,
        NULL::text AS city,   
        ia.profile_picture,
        ia.top_collaboration,
        ia.niche_secondary,
        ia.other_social_media,
        ia.bio_data,
        NULL AS age,     
        cmm.age_group,
        ia.mention,
        ia.hashtags,
        ia.analyzed_date,
        -- Sorting logic to get the latest analysis per creator
        ROW_NUMBER() OVER (
            PARTITION BY ia.username 
            ORDER BY ia.analyzed_date DESC
        ) as latest_rank
    FROM {{ source('bronze_source', 'instagram_analyzed') }} ia  
    INNER JOIN {{ source('bronze_source', 'meta_creators_marketplace') }} cmm USING(username)
)

SELECT 
    first_name,
    last_name,
    country,
    primary_social_link,
    niche_primary,
    follower_count::int,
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
FROM ranked_creators
WHERE latest_rank = 1

-- {% if is_incremental() %}
--   AND username NOT IN (SELECT username FROM {{ this }})
-- {% endif %}