import { describe, expect, it } from 'vitest'
import { validateEventForm } from './validateEventForm'

describe('validateEventForm', () => {
  const tokenRecipient = [{ token: 'FCM_TOKEN', platform: 'android', provider: 'fcm' }]

  it('returns idError or ttlError when present', () => {
    expect(
      validateEventForm({
        type: 'notification',
        payload: { tokens: tokenRecipient, notification: { title: 'Hi' } },
        idError: 'Event ID too long',
      })
    ).toBe('Event ID too long')

    expect(
      validateEventForm({
        type: 'notification',
        payload: { tokens: tokenRecipient, notification: { title: 'Hi' } },
        ttlError: 'Invalid TTL',
      })
    ).toBe('Invalid TTL')
  })

  it('requires at least one token or user_id/user_ids', () => {
    expect(
      validateEventForm({
        type: 'notification',
        payload: { notification: { title: 'Hi' } },
      })
    ).toBe('Provide at least one device token or user_id/user_ids.')
  })

  it('accepts notification with only a title', () => {
    expect(
      validateEventForm({
        type: 'notification',
        payload: { tokens: tokenRecipient, notification: { title: 'Only title' } },
      })
    ).toBeNull()
  })

  it('accepts notification with only a body', () => {
    expect(
      validateEventForm({
        type: 'notification',
        payload: { user_id: 'user-1', notification: { body: 'Only body' } },
      })
    ).toBeNull()
  })

  it('rejects notification with neither title nor body', () => {
    expect(
      validateEventForm({
        type: 'notification',
        payload: { tokens: tokenRecipient },
      })
    ).toBe('Visible notifications require at least a notification title or body.')
  })

  it('allows data events without notification fields and rejects apns_voip on non-voip', () => {
    expect(
      validateEventForm({
        type: 'data',
        payload: { tokens: tokenRecipient },
      })
    ).toBeNull()

    expect(
      validateEventForm({
        type: 'notification',
        payload: {
          tokens: [{ token: 't1', platform: 'ios', provider: 'apns_voip' }],
          notification: { title: 'Hi' },
        },
      })
    ).toBe('apns_voip provider is only supported for Incoming Call (VoIP) events.')
  })
})
