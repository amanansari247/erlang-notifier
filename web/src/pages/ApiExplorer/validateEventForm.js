export function validateEventForm({ type, payload, idError = null, ttlError = null }) {
  if (idError) return idError
  if (ttlError) return ttlError
  const hasUsers = Boolean(payload?.user_id || payload?.user_ids?.length)
  const hasTokens = Boolean(payload?.tokens?.length)
  if (!hasUsers && !hasTokens) {
    return 'Provide at least one device token or user_id/user_ids.'
  }
  if (type === 'notification' && !payload?.notification?.title && !payload?.notification?.body) {
    return 'Visible notifications require at least a notification title or body.'
  }
  if (type !== 'voip' && payload?.tokens?.some((t) => t.provider === 'apns_voip')) {
    return 'apns_voip provider is only supported for Incoming Call (VoIP) events.'
  }
  return null
}
