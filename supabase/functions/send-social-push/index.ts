// Supabase Edge Function: send-social-push
// Triggered by a Supabase Database Webhook on INSERT -> public.social_notifications.
//
// Required Edge Function Secrets (NEVER put these in Flutter code):
//   - SUPABASE_URL                  (auto-provided by Supabase)
//   - SUPABASE_SERVICE_ROLE_KEY     (auto-provided by Supabase)
//   - PUSH_WEBHOOK_SECRET           (shared random secret set on the DB webhook header `x-webhook-secret`)
//   - FIREBASE_SERVICE_ACCOUNT_JSON (full JSON contents of your Firebase Admin service account key)
//
// Deploy:
//   supabase functions deploy send-social-push --no-verify-jwt

import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.49.1';

interface NotificationRecord {
  id: string;
  recipient_id: string;
  actor_id: string;
  event_type:
    | 'friend_request_received'
    | 'friend_request_accepted'
    | 'room_invitation_received';
  entity_id: string;
  title: string;
  body: string;
}

interface ServiceAccount {
  project_id: string;
  client_email: string;
  private_key: string;
}

const CHANNEL_SOCIAL = 'miee_social_requests';
const CHANNEL_ROOMS = 'miee_room_invitations';

function base64UrlEncode(input: Uint8Array | string): string {
  const bytes = typeof input === 'string' ? new TextEncoder().encode(input) : input;
  let binary = '';
  for (const b of bytes) binary += String.fromCharCode(b);
  return btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

async function importPrivateKey(pem: string): Promise<CryptoKey> {
  const cleaned = pem
    .replace(/-----BEGIN PRIVATE KEY-----/, '')
    .replace(/-----END PRIVATE KEY-----/, '')
    .replace(/\s+/g, '');
  const binary = atob(cleaned);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
  return await crypto.subtle.importKey(
    'pkcs8',
    bytes.buffer,
    { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' },
    false,
    ['sign'],
  );
}

async function getFcmAccessToken(sa: ServiceAccount): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  const header = base64UrlEncode(JSON.stringify({ alg: 'RS256', typ: 'JWT' }));
  const claim = base64UrlEncode(
    JSON.stringify({
      iss: sa.client_email,
      scope: 'https://www.googleapis.com/auth/firebase.messaging',
      aud: 'https://oauth2.googleapis.com/token',
      iat: now,
      exp: now + 3600,
    }),
  );
  const signingInput = `${header}.${claim}`;
  const key = await importPrivateKey(sa.private_key);
  const sig = new Uint8Array(
    await crypto.subtle.sign(
      'RSASSA-PKCS1-v1_5',
      key,
      new TextEncoder().encode(signingInput),
    ),
  );
  const jwt = `${signingInput}.${base64UrlEncode(sig)}`;

  const tokenRes = await fetch('https://oauth2.googleapis.com/token', {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({
      grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
      assertion: jwt,
    }),
  });
  if (!tokenRes.ok) {
    throw new Error(`OAuth token exchange failed: ${tokenRes.status}`);
  }
  const data = await tokenRes.json();
  return data.access_token as string;
}

function resolveDeepLinkRoute(record: NotificationRecord): {
  route: string;
  channelId: string;
} {
  switch (record.event_type) {
    case 'friend_request_received':
      return { route: '/friends?tab=1', channelId: CHANNEL_SOCIAL };
    case 'friend_request_accepted':
      return { route: `/friends/${record.actor_id}`, channelId: CHANNEL_SOCIAL };
    case 'room_invitation_received':
      // Opens the inbox so recipient must explicitly accept or decline.
      // Never auto-joins the room from a notification tap.
      return { route: '/friends?tab=2', channelId: CHANNEL_ROOMS };
  }
}

Deno.serve(async (req) => {
  if (req.method !== 'POST') {
    return new Response('Method Not Allowed', { status: 405 });
  }

  const webhookSecret = Deno.env.get('PUSH_WEBHOOK_SECRET');
  const providedSecret = req.headers.get('x-webhook-secret');
  if (!webhookSecret || providedSecret !== webhookSecret) {
    return new Response('Unauthorized', { status: 401 });
  }

  const supabaseUrl = Deno.env.get('SUPABASE_URL')!;
  const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
  const saJson = Deno.env.get('FIREBASE_SERVICE_ACCOUNT_JSON');
  if (!saJson) {
    return new Response('Missing FIREBASE_SERVICE_ACCOUNT_JSON secret', {
      status: 500,
    });
  }

  const payload = await req.json();
  const record = (payload?.record ?? payload) as NotificationRecord | undefined;
  if (!record?.id || !record.recipient_id || !record.event_type) {
    return new Response('Invalid payload', { status: 400 });
  }

  const supabase = createClient(supabaseUrl, serviceRoleKey);

  // 1. Idempotency guard: claim notification_id once
  const { error: claimErr } = await supabase.from('push_delivery_log').insert({
    notification_id: record.id,
    status: 'processing',
  });
  if (claimErr) {
    // Already processed or in flight
    return Response.json({ skipped: true, reason: 'duplicate_event' });
  }

  try {
    // 2. Validate that the underlying event is still actionable
    if (record.event_type === 'friend_request_received') {
      const { data: fr } = await supabase
        .from('friend_requests')
        .select('status')
        .eq('id', record.entity_id)
        .maybeSingle();
      if (!fr || fr.status !== 'pending') {
        await supabase
          .from('push_delivery_log')
          .update({ status: 'skipped', last_error: 'request_not_pending', updated_at: new Date().toISOString() })
          .eq('notification_id', record.id);
        return Response.json({ skipped: true, reason: 'request_not_pending' });
      }
    } else if (record.event_type === 'room_invitation_received') {
      const { data: inv } = await supabase
        .from('room_invitations')
        .select('status, expires_at, room_id')
        .eq('id', record.entity_id)
        .maybeSingle();
      const expired = inv?.expires_at && new Date(inv.expires_at).getTime() <= Date.now();
      if (!inv || inv.status !== 'pending' || expired) {
        await supabase
          .from('push_delivery_log')
          .update({ status: 'skipped', last_error: 'invitation_inactive_or_expired', updated_at: new Date().toISOString() })
          .eq('notification_id', record.id);
        return Response.json({ skipped: true, reason: 'invitation_inactive_or_expired' });
      }
    }

    // 3. Load all active Android device tokens for this recipient (multi-device)
    const { data: tokens, error: tokErr } = await supabase
      .from('user_device_tokens')
      .select('id, fcm_token')
      .eq('user_id', record.recipient_id)
      .eq('is_active', true);

    if (tokErr) throw tokErr;
    if (!tokens || tokens.length === 0) {
      await supabase
        .from('push_delivery_log')
        .update({ status: 'skipped', last_error: 'no_active_tokens', updated_at: new Date().toISOString() })
        .eq('notification_id', record.id);
      return Response.json({ skipped: true, reason: 'no_active_tokens' });
    }

    // 4. Send FCM HTTP v1 notification to every active device token
    const sa = JSON.parse(saJson) as ServiceAccount;
    const accessToken = await getFcmAccessToken(sa);
    const { route, channelId } = resolveDeepLinkRoute(record);
    const endpoint = `https://fcm.googleapis.com/v1/projects/${sa.project_id}/messages:send`;

    let succeeded = 0;
    const invalidTokenIds: string[] = [];

    for (const row of tokens) {
      const fcmRes = await fetch(endpoint, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${accessToken}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({
          message: {
            token: row.fcm_token,
            notification: {
              title: record.title,
              body: record.body || '',
            },
            data: {
              event_type: record.event_type,
              notification_id: record.id,
              entity_id: record.entity_id,
              actor_id: record.actor_id,
              route,
            },
            android: {
              priority: 'HIGH',
              notification: {
                channel_id: channelId,
                sound: 'default',
                click_action: 'FLUTTER_NOTIFICATION_CLICK',
              },
            },
          },
        }),
      });

      if (fcmRes.ok) {
        succeeded++;
      } else {
        const errBody = await fcmRes.text();
        if (
          fcmRes.status === 404 ||
          errBody.includes('UNREGISTERED') ||
          errBody.includes('INVALID_ARGUMENT')
        ) {
          invalidTokenIds.push(row.id as string);
        }
      }
    }

    if (invalidTokenIds.length > 0) {
      await supabase
        .from('user_device_tokens')
        .delete()
        .in('id', invalidTokenIds);
    }

    await supabase
      .from('push_delivery_log')
      .update({
        status: succeeded > 0 ? 'sent' : 'failed',
        tokens_attempted: tokens.length,
        tokens_succeeded: succeeded,
        tokens_removed: invalidTokenIds.length,
        updated_at: new Date().toISOString(),
      })
      .eq('notification_id', record.id);

    return Response.json({
      sent: succeeded,
      attempted: tokens.length,
      removed: invalidTokenIds.length,
    });
  } catch (err) {
    const msg = err instanceof Error ? err.message : String(err);
    await supabase
      .from('push_delivery_log')
      .update({
        status: 'failed',
        last_error: msg,
        updated_at: new Date().toISOString(),
      })
      .eq('notification_id', record.id);
    return new Response(msg, { status: 500 });
  }
});
