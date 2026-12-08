-- name: InsertUser :execrows
INSERT INTO users (id) VALUES ($1);

-- name: InsertUserProfileRecord :execrows
INSERT INTO user_profiles (id, user_id, image_id, name, created_at) VALUES ($1, $2, $3, $4, $5);

-- name: InsertEventRecord :execrows
INSERT INTO events (id, organizer_user_id, created_at) VALUES ($1, $2, $3);

-- name: InsertEventRevisionRecord :execrows
INSERT INTO event_revisions (id, event_id, title, body, image_id, venue_name, venue_address_line1, venue_address_line2, venue_locality, venue_administrative_area, venue_postal_code, venue_country_code, venue_latitude, venue_longitude, registration_starts_at, registration_ends_at, starts_at, ends_at, answers_published_at, capacity, entry_fee_minor_amount, entry_fee_currency_code, visibility, published_at, canceled_at, created_at) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15, $16, $17, $18, $19, $20, $21, $22, $23, $24, $25, $26);

-- name: InsertEventParticipantRecord :execrows
INSERT INTO event_participants (id, event_id, user_id, status, created_at) VALUES ($1, $2, $3, $4, $5);

-- name: InsertEventQuestionRecord :execrows
INSERT INTO event_questions (id, event_id, question_number, created_at) VALUES ($1, $2, $3, $4);

-- name: InsertEventQuestionRevisionRecord :execrows
INSERT INTO event_question_revisions (id, event_question_id, image_id, note, created_at) VALUES ($1, $2, $3, $4, $5);

-- name: InsertEventRegionScoreRuleRecord :execrows
INSERT INTO event_region_score_rules (event_id, wine_region_type_id, points, created_at) VALUES ($1, $2, $3, $4);

-- name: InsertEventQuestionCorrectAnswerRecord :execrows
INSERT INTO event_question_correct_answers (id, event_question_id, created_at) VALUES ($1, $2, $3);

-- name: InsertEventQuestionCorrectAnswerRevisionRecord :execrows
INSERT INTO event_question_correct_answer_revisions (id, event_question_correct_answer_id, wine_region_id, vintage, alcohol_by_volume, created_at) VALUES ($1, $2, $3, $4, $5, $6);

-- name: InsertEventQuestionCorrectAnswerVarietyRecord :execrows
INSERT INTO event_question_correct_answer_revision_varieties (event_question_correct_answer_revision_id, wine_variety_id, created_at) VALUES ($1, $2, $3);

-- name: InsertEventQuestionResponseRecord :execrows
INSERT INTO event_question_responses (id, event_question_id, user_id, created_at) VALUES ($1, $2, $3, $4);

-- name: InsertEventQuestionResponseRevisionRecord :execrows
INSERT INTO event_question_response_revisions (id, event_question_response_id, wine_region_id, vintage, alcohol_by_volume, note, submitted_at) VALUES ($1, $2, $3, $4, $5, $6, $7);

-- name: InsertEventQuestionResponseVarietyRecord :execrows
INSERT INTO event_question_response_revision_varieties (event_question_response_revision_id, wine_variety_id, created_at) VALUES ($1, $2, $3);
