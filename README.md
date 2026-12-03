# BorrowIT

BorrowIT is a campus equipment-lending application. It uses React and TypeScript for the web client, Firebase Authentication for user identity, and Supabase PostgreSQL, Row Level Security, Realtime, Storage, database functions, and scheduled jobs for application data and workflows.

## Local development

1. Install Node.js and the Supabase CLI.
2. Configure the local environment variables required by `src/lib/supabase.ts` and the Firebase configuration. Do not commit environment files or credentials.
3. Install dependencies with `npm install`.
4. Start the client with `npm run dev`.
5. Link the intended Supabase project and apply database changes with `supabase db push`.

The rental-workflow migration schedules request expiry, due-soon, overdue, and account-restriction cleanup jobs to run every minute through `pg_cron`.

## Role-specific access

- **Borrower:** students submit individual requests for approved equipment.
- **Lender:** students create and manage their own listings, set availability, and handle incoming requests, pickups, and returns. Lenders cannot submit borrowing requests.
- **Faculty:** faculty use employee-number profiles and can create course/department reservations for up to 20 items at a time. Course and department are required, the reservation period is limited to 30 days (including extensions), and each item's lender reviews that item separately. Faculty cannot submit individual student requests or create/manage listings.
- **Admin:** manages users, equipment approvals, disputes, and reports.

The database enforces these rules; hiding a page in the client is not the security boundary. Apply `supabase/migrations/20261204020500_faculty_course_reservations.sql` to the intended Supabase project (`supabase db push`) before using the faculty reservation workflow. Verify in staging that Borrower accounts cannot create listings or course reservations, Lender accounts cannot submit borrowing requests and can only act on requests for their own items, Faculty accounts cannot create or manage listings, Faculty reservations require course and department details and respect the 30-day limit, and each lender can act only on requests for their own items.

## Server-side email delivery

Email notifications are queued in `notification_delivery` and sent by the `send-notifications` Supabase Edge Function. The function uses EmailJS server-side credentials; the browser no longer sends notification email.

1. Deploy the function: `supabase functions deploy send-notifications --project-ref <project-ref>`.
2. Set function secrets without committing them:

   ```powershell
   supabase secrets set --project-ref <project-ref> `
     NOTIFICATION_WEBHOOK_SECRET=<random-secret> `
     EMAILJS_SERVICE_ID=<service-id> `
     EMAILJS_TEMPLATE_ID=<template-id> `
     EMAILJS_PUBLIC_KEY=<public-key> `
     EMAILJS_PRIVATE_KEY=<private-key> `
     BORROWIT_APP_URL=<deployed-app-url>
   ```

3. In Supabase Vault, store the function URL as `borrowit_email_worker_url` and the same webhook secret as `borrowit_email_worker_secret`. The URL format is `https://<project-ref>.supabase.co/functions/v1/send-notifications`.
4. Enable `pg_net` in the project database, then schedule the worker once per minute. Run this in the Supabase SQL editor:

   ```sql
   create extension if not exists pg_net with schema extensions;

   select cron.schedule(
     'borrowit-email-worker',
     '* * * * *',
     $job$
       select net.http_post(
         url := (
           select decrypted_secret
           from vault.decrypted_secrets
           where name = 'borrowit_email_worker_url'
           limit 1
         ),
         headers := jsonb_build_object(
           'content-type', 'application/json',
           'x-borrowit-secret', (
             select decrypted_secret
             from vault.decrypted_secrets
             where name = 'borrowit_email_worker_secret'
             limit 1
           )
         ),
         body := '{}'::jsonb
       );
     $job$
   );
   ```

   Avoid creating duplicate schedules if the job already exists. Confirm delivery by checking `notification_delivery` for `Sent` rows and review failed attempts before demonstrating email behavior.

## Requirement verification limits

The application code and database workflows can be exercised locally or in the deployed project. They cannot alone prove the 99% uptime target, sub-three-second performance under normal school-hour load, encryption settings of the hosted services, or the five-minute first-time-user completion target. Those require provider configuration evidence, performance/uptime monitoring, and timed usability tests. Do not report those targets as verified until that evidence is collected.
