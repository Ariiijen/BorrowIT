import { createClient } from 'https://esm.sh/@supabase/supabase-js@2'

const jsonHeaders = { 'content-type': 'application/json' }

function constantTimeEquals(left: string, right: string) {
  if (left.length !== right.length) return false
  let difference = 0
  for (let index = 0; index < left.length; index += 1) {
    difference |= left.charCodeAt(index) ^ right.charCodeAt(index)
  }
  return difference === 0
}

Deno.serve(async (request) => {
  if (request.method !== 'POST') {
    return new Response(JSON.stringify({ error: 'Method not allowed' }), {
      status: 405,
      headers: jsonHeaders,
    })
  }

  const webhookSecret = Deno.env.get('NOTIFICATION_WEBHOOK_SECRET')
  const suppliedSecret = request.headers.get('x-borrowit-secret') ?? ''
  if (!webhookSecret || !constantTimeEquals(suppliedSecret, webhookSecret)) {
    return new Response(JSON.stringify({ error: 'Unauthorized' }), {
      status: 401,
      headers: jsonHeaders,
    })
  }

  const supabaseUrl = Deno.env.get('SUPABASE_URL')
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')
  const emailServiceId = Deno.env.get('EMAILJS_SERVICE_ID')
  const emailTemplateId = Deno.env.get('EMAILJS_TEMPLATE_ID')
  const emailPublicKey = Deno.env.get('EMAILJS_PUBLIC_KEY')
  const emailPrivateKey = Deno.env.get('EMAILJS_PRIVATE_KEY')
  const appBaseUrl = Deno.env.get('BORROWIT_APP_URL')
  if (!supabaseUrl || !serviceRoleKey || !emailServiceId || !emailTemplateId || !emailPublicKey || !emailPrivateKey || !appBaseUrl) {
    return new Response(JSON.stringify({ error: 'Notification delivery is not configured' }), {
      status: 500,
      headers: jsonHeaders,
    })
  }

  const supabase = createClient(supabaseUrl, serviceRoleKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  })
  const { data: deliveries, error: claimError } = await supabase.rpc('claim_notification_deliveries', {
    p_limit: 5,
  })
  if (claimError) {
    console.error('Unable to claim notification deliveries', claimError.message)
    return new Response(JSON.stringify({ error: 'Unable to claim notification deliveries' }), {
      status: 500,
      headers: jsonHeaders,
    })
  }

  let sent = 0
  let failed = 0
  for (const delivery of deliveries ?? []) {
    let deliveryError: string | null = null
    try {
      const emailResponse = await fetch('https://api.emailjs.com/api/v1.0/email/send', {
        method: 'POST',
        headers: jsonHeaders,
        signal: AbortSignal.timeout(15_000),
        body: JSON.stringify({
          service_id: emailServiceId,
          template_id: emailTemplateId,
          user_id: emailPublicKey,
          accessToken: emailPrivateKey,
          template_params: {
            to_email: delivery.email,
            notification_type: delivery.notification_type,
            message: delivery.message,
            workspace_url: `${appBaseUrl.replace(/\/$/, '')}/notifications`,
            name: 'BorrowIT',
          },
        }),
      })
      if (!emailResponse.ok) deliveryError = `Email provider returned HTTP ${emailResponse.status}`
    } catch (error) {
      deliveryError = error instanceof Error ? error.message : 'Email provider request failed'
    }

    const update = deliveryError
      ? await supabase
        .from('notification_delivery')
        .update({
          status: delivery.attempts >= 5 ? 'Failed' : 'Pending',
          last_attempt_at: new Date().toISOString(),
          error_message: deliveryError.slice(0, 1000),
          locked_at: null,
        })
        .eq('id', delivery.delivery_id)
        .eq('attempts', delivery.attempts)
        .eq('status', 'Pending')
        .select('id')
      : await supabase
        .from('notification_delivery')
        .update({
          status: 'Sent',
          last_attempt_at: new Date().toISOString(),
          error_message: null,
          locked_at: null,
        })
        .eq('id', delivery.delivery_id)
        .eq('attempts', delivery.attempts)
        .eq('status', 'Pending')
        .select('id')

    if (update.error) {
      console.error('Unable to update notification delivery', update.error.message)
      return new Response(JSON.stringify({ error: 'Unable to update notification delivery status' }), {
        status: 500,
        headers: jsonHeaders,
      })
    }
    if (update.data?.length === 0) continue
    if (deliveryError) failed += 1
    else sent += 1
  }

  return new Response(JSON.stringify({ claimed: deliveries?.length ?? 0, sent, failed }), {
    status: 200,
    headers: jsonHeaders,
  })
})
