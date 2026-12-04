# Backlog

Known gaps to pick up later.

- No single-job endpoint; 409 handling uses the job in the error body and then refreshes the list (ask ERP for `rider_api.get_job` if needed).
- iOS has no location usage text, so no location is sent on iOS (fix with the GPS feature, K).
- The job details map still requests location permission when it opens (review in K).
