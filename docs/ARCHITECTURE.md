# NEXORA Architecture — Initial baseline

## Product principles
- Local-first: essential student records should remain usable offline.
- Privacy: API secrets must never ship in the APK.
- Explicit consent: destructive AI operations require confirmation.
- Honest status: a module is only complete after implementation and testing.
- Accessibility: touch targets, contrast and scalable text should be checked on-device.

## Planned domain entities
- UserProfile
- Subject
- TimetableEntry
- Reminder
- Task
- Assignment
- Chapter
- StudyPlan
- StudySession
- Exam
- Note
- LearningResource
- AppSettings

## Planned layers
Presentation (Flutter widgets)
→ Application (Riverpod controllers/use cases)
→ Domain (entities, validation, scheduling rules)
→ Data (Drift/SQLite repositories)
→ Platform adapters (notifications, files, Android lifecycle)

Optional cloud:
Flutter client → authenticated FastAPI API → AI orchestration and sync services → PostgreSQL.

## AI action safety
1. Parse natural-language intent into a typed action proposal.
2. Validate required fields and dates on the server and client.
3. Show a human-readable preview.
4. Ask confirmation for deletion, bulk edits or consequential rescheduling.
5. Execute through a narrow application use case.
6. Return the persisted result and audit event.
7. Never allow model-generated SQL or arbitrary code execution.

## Notification reliability
Use timezone-aware scheduling, stable notification IDs, permission checks, exact-alarm capability checks where applicable, and reschedule persisted reminders after device reboot or app update. Verify on physical Android versions targeted by release.
