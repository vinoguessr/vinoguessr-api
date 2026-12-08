-- name: CancelParticipant :execrows
UPDATE event_participants SET status='canceled' WHERE id=$1;

-- name: CountActiveParticipants :many
-- swift-result: Int
SELECT count(*) AS count FROM event_participants WHERE event_id=$1 AND status IN ('registered','attended');

-- name: CreateImageIfAbsent :execrows
INSERT INTO images (id,user_id,cloudflare_image_id,created_at) VALUES($1,$2,$3,$4) ON CONFLICT (cloudflare_image_id) DO NOTHING;

-- name: CreatePasskeyCredential :execrows
INSERT INTO passkey_credentials (id,user_id,public_key) VALUES ($1,$2::uuid,$3::bytea);

-- name: CreatePasskeySignCount :execrows
INSERT INTO passkey_credential_sign_counts (id,passkey_credential_id,sign_count) VALUES ($1::uuid,$2,$3);

-- name: CreateUser :execrows
INSERT INTO users (id) VALUES ($1::uuid);

-- name: CreateUserEmailIfAbsent :execrows
INSERT INTO user_email (user_id,email) VALUES ($1::uuid,$2) ON CONFLICT (user_id,email) DO NOTHING;

-- name: DeleteEventRegionScoreRules :execrows
DELETE FROM event_region_score_rules WHERE event_id=$1;

-- name: FindActiveParticipant :many
-- swift-result: EventParticipantRecord
SELECT id, event_id, user_id, status, created_at FROM event_participants WHERE event_id=$1 AND user_id=$2 AND status IN ('registered','attended') LIMIT 1;

-- name: FindCloudflareImage :many
-- swift-result: ImageRecord
SELECT id, user_id, cloudflare_image_id, created_at FROM images WHERE cloudflare_image_id=$1;

-- name: FindEmailExists :many
-- swift-result: Int
SELECT 1 AS found FROM user_email WHERE email=$1;

-- name: FindEmailUserID :many
-- swift-result: String
SELECT user_id::text FROM user_email WHERE email=$1;

-- name: FindEvent :many
-- swift-result: EventRecord
SELECT id, organizer_user_id, created_at FROM events WHERE id=$1;

-- name: FindEventQuestion :many
-- swift-result: EventQuestionRecord
SELECT id, event_id, question_number, created_at FROM event_questions WHERE id=$1 AND event_id=$2;

-- name: FindImage :many
-- swift-result: ImageRecord
SELECT id, user_id, cloudflare_image_id, created_at FROM images WHERE id=$1;

-- name: FindLatestCorrectAnswerRevision :many
-- swift-result: EventQuestionCorrectAnswerRevisionRecord
SELECT id, event_question_correct_answer_id, wine_region_id, vintage, alcohol_by_volume, created_at FROM event_question_correct_answer_revisions WHERE event_question_correct_answer_id=$1 ORDER BY created_at DESC,id DESC LIMIT 1;

-- name: FindLatestEventRevision :many
-- swift-result: EventRevisionRecord
SELECT id, event_id, title, body, image_id, venue_name, venue_address_line1, venue_address_line2, venue_locality, venue_administrative_area, venue_postal_code, venue_country_code, venue_latitude, venue_longitude, registration_starts_at, registration_ends_at, starts_at, ends_at, answers_published_at, capacity, entry_fee_minor_amount, entry_fee_currency_code, visibility, published_at, canceled_at, created_at FROM event_revisions WHERE event_id=$1 ORDER BY created_at DESC,id DESC LIMIT 1;

-- name: FindLatestPasskeySignCount :many
-- swift-result: Int64
SELECT sign_count FROM passkey_credential_sign_counts WHERE passkey_credential_id=$1 ORDER BY sign_count DESC,id DESC LIMIT 1;

-- name: FindLatestResponseRevision :many
-- swift-result: EventQuestionResponseRevisionRecord
SELECT id, event_question_response_id, wine_region_id, vintage, alcohol_by_volume, note, submitted_at FROM event_question_response_revisions WHERE event_question_response_id=$1 ORDER BY submitted_at DESC,id DESC LIMIT 1;

-- name: FindLatestUserProfile :many
-- swift-result: UserProfileRecord
SELECT id, user_id, image_id, name, created_at FROM user_profiles WHERE user_id=$1 ORDER BY created_at DESC,id DESC LIMIT 1;

-- name: FindOwnedImage :many
-- swift-result: ImageRecord
SELECT id, user_id, cloudflare_image_id, created_at FROM images WHERE id=$1 AND user_id=$2;

-- name: FindParticipant :many
-- swift-result: EventParticipantRecord
SELECT id, event_id, user_id, status, created_at FROM event_participants WHERE event_id=$1 AND user_id=$2;

-- name: FindPasskeyCredentialExists :many
-- swift-result: Int
SELECT 1 AS found FROM passkey_credentials WHERE id=$1;

-- name: FindQuestionCorrectAnswer :many
-- swift-result: EventQuestionCorrectAnswerRecord
SELECT id, event_question_id, created_at FROM event_question_correct_answers WHERE event_question_id=$1;

-- name: FindQuestionResponse :many
-- swift-result: EventQuestionResponseRecord
SELECT id, event_question_id, user_id, created_at FROM event_question_responses WHERE event_question_id=$1 AND user_id=$2;

-- name: ListCorrectAnswerVarieties :many
-- swift-result: EventQuestionCorrectAnswerVarietyRecord
SELECT event_question_correct_answer_revision_id, wine_variety_id, created_at FROM event_question_correct_answer_revision_varieties WHERE event_question_correct_answer_revision_id=$1 ORDER BY wine_variety_id;

-- name: ListEventBatchScoreRules :many
-- swift-result: EventRegionScoreRuleRecord
SELECT event_id, wine_region_type_id, points, created_at FROM event_region_score_rules WHERE event_id IN (SELECT value::uuid FROM jsonb_array_elements_text($1::jsonb)) ORDER BY event_id,wine_region_type_id;

-- name: ListEventQuestions :many
-- swift-result: EventQuestionRecord
SELECT id, event_id, question_number, created_at FROM event_questions WHERE event_id=$1 ORDER BY question_number,id;

-- name: ListEventRegionScoreRules :many
-- swift-result: EventRegionScoreRuleRecord
SELECT event_id, wine_region_type_id, points, created_at FROM event_region_score_rules WHERE event_id=$1 ORDER BY wine_region_type_id;

-- name: ListEvents :many
-- swift-result: EventRecord
SELECT id, organizer_user_id, created_at FROM events;

-- name: ListLatestEventRevisions :many
-- swift-result: EventRevisionRecord
SELECT DISTINCT ON (event_id) id, event_id, title, body, image_id, venue_name, venue_address_line1, venue_address_line2, venue_locality, venue_administrative_area, venue_postal_code, venue_country_code, venue_latitude, venue_longitude, registration_starts_at, registration_ends_at, starts_at, ends_at, answers_published_at, capacity, entry_fee_minor_amount, entry_fee_currency_code, visibility, published_at, canceled_at, created_at FROM event_revisions WHERE event_id IN (SELECT value::uuid FROM jsonb_array_elements_text($1::jsonb)) ORDER BY event_id,created_at DESC,id DESC;

-- name: ListLatestQuestionRevisions :many
-- swift-result: EventQuestionRevisionRecord
SELECT DISTINCT ON (r.event_question_id) r.id, r.event_question_id, r.image_id, r.note, r.created_at FROM event_question_revisions r JOIN event_questions q ON q.id=r.event_question_id WHERE q.event_id=$1 ORDER BY r.event_question_id,r.created_at DESC,r.id DESC;

-- name: ListOrganizedEvents :many
-- swift-result: EventRecord
SELECT id, organizer_user_id, created_at FROM events WHERE organizer_user_id=$1;

-- name: ListParticipants :many
-- swift-result: EventParticipantRecord
SELECT id, event_id, user_id, status, created_at FROM event_participants WHERE event_id=$1 ORDER BY created_at,id;

-- name: ListParticipatingEvents :many
-- swift-result: EventRecord
SELECT e.id, e.organizer_user_id, e.created_at FROM events e JOIN event_participants p ON e.id=p.event_id WHERE p.user_id=$1 AND p.status IN ('registered','waitlisted','attended');

-- name: ListQuestionResponses :many
-- swift-result: EventQuestionResponseRecord
SELECT id, event_question_id, user_id, created_at FROM event_question_responses WHERE event_question_id=$1 ORDER BY created_at,id;

-- name: ListResponseVarieties :many
-- swift-result: EventQuestionResponseVarietyRecord
SELECT event_question_response_revision_id, wine_variety_id, created_at FROM event_question_response_revision_varieties WHERE event_question_response_revision_id=$1 ORDER BY wine_variety_id;

-- name: ListUserEmails :many
-- swift-result: UserEmail
SELECT user_id, email, created_at FROM user_email WHERE user_id=$1 ORDER BY created_at,email;

-- name: ListUserQuestionResponses :many
-- swift-result: EventQuestionResponseRecord
SELECT id, event_question_id, user_id, created_at FROM event_question_responses WHERE event_question_id=$1 AND user_id=$2 ORDER BY created_at,id;

-- name: ListWineRegionTypes :many
-- swift-result: WineRegionTypeRecord
SELECT id, code, name, created_at FROM wine_region_types ORDER BY name;

-- name: ListWineRegions :many
-- swift-result: WineRegionRecord
SELECT id, parent_region_id, wine_region_type_id, name, created_at FROM wine_regions ORDER BY name;

-- name: ListWineStyles :many
-- swift-result: WineStyleRecord
SELECT id, code, name, created_at FROM wine_styles ORDER BY name;

-- name: ListWineVarieties :many
-- swift-result: WineVarietyRecord
SELECT id, name, created_at FROM wine_varieties ORDER BY name;

-- name: ListWineVarietyStyles :many
-- swift-result: WineVarietyStyleRecord
SELECT wine_variety_id, wine_style_id, created_at FROM wine_variety_styles;

-- name: LockEvent :execrows
SELECT id FROM events WHERE id=$1 FOR UPDATE;

-- name: LockEventQuestion :execrows
SELECT id FROM event_questions WHERE id=$1 FOR UPDATE;

-- name: LockPasskeyCredential :many
-- swift-result: StoredPasskeyCredential
SELECT user_id::text AS "userID",public_key AS "publicKey" FROM passkey_credentials WHERE id=$1 FOR UPDATE;

-- name: ListUsersByIDs :many
-- swift-result: User
SELECT id FROM users WHERE id IN (SELECT value::uuid FROM jsonb_array_elements_text($1::jsonb));
