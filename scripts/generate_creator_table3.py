#!/usr/bin/env python3
"""Validate and materialize the complete table-3 creator document contract.

Input may be a tab-separated export (the supplied format) or JSON Lines.
Output is JSON Lines with every table-3 field present; missing source fields are
written as null rather than dropped. This is an ingestion helper only: dbt
still materializes bronze.creator_jsonlprofiles_table3 in the warehouse.
"""
from __future__ import annotations

import argparse
import csv
import json
from pathlib import Path

TABLE3_COLUMNS = """username platform creator_full_name email bio profile_picture_url followers_count total_collaborations total_posts portfolio_video_urls phone_number primary_social_link other_social_links primary_niche secondary_niches country state city zip_code latitude longitude creator_tier creator_type influencer_score user_generated_content_score average_likes average_comments average_shares average_engagement median_engagement engagement_rate comment_based_engagement_rate likes_based_engagement_rate_available likes_hidden_ratio engagement_data_quality engagement_volatility top_post_engagement lowest_post_engagement consistency_score consistency_label posting_frequency_days creator_posts_per_week creator_quality_score estimated_reach estimated_media_value unique_collaboration_post_percentage bio_ugc_strong_signals bio_influencer_strong_signals bio_commercial_signals bio_has_email bio_has_link bio_has_location_mention bio_ugc_score bio_influencer_score content_niche_confidence content_niche_post_votes content_niche_keyword_hits content_top_hashtags content_top_mentions content_average_mention_count content_caption_ugc_signal content_caption_influencer_signal content_product_signal content_call_to_action_signal content_average_sentiment_score content_dominant_sentiment content_average_caption_length content_average_hashtag_count content_question_post_ratio content_likes_hidden_ratio content_engagement_data_quality risk_is_low_comment_ratio risk_is_high_volatility risk_is_inactive_creator risk_is_engagement_suspicious risk_is_niche_mismatch risk_is_likes_hidden risk_reasons inferred_age_group inferred_gender inferred_age inferred_dob pricing_15_seconds pricing_30_seconds pricing_60_seconds pricing_1_to_5_minutes pricing_greater_than_5_minutes""".split()


def rows(path: Path):
    with path.open("r", encoding="utf-8", newline="") as handle:
        if path.suffix.lower() in {".jsonl", ".ndjson", ".json"}:
            for line in handle:
                if line.strip():
                    value = json.loads(line)
                    yield value if isinstance(value, dict) else {}
        else:
            yield from csv.DictReader(handle, delimiter="\t")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("input", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    args.output.parent.mkdir(parents=True, exist_ok=True)
    count = 0
    with args.output.open("w", encoding="utf-8") as handle:
        for source in rows(args.input):
            document = {column: source.get(column) for column in TABLE3_COLUMNS}
            handle.write(json.dumps(document, ensure_ascii=False) + "\n")
            count += 1
    print(f"wrote {count} complete table-3 documents with {len(TABLE3_COLUMNS)} columns to {args.output}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
