import { useMemo, useState } from 'react'
import { Play } from 'lucide-react'
import { PLATFORMS, PROVIDERS } from '../../constants/api'
import { Alert } from '../../components/ui/Alert'
import { Button } from '../../components/ui/Button'
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from '../../components/ui/Card'
import { Input, Label, Select } from '../../components/ui/Field'
import { HighlightedCode } from './JsonHighlight'

export function RegisterTokenForm({ executing, onExecute }) {
  const [userId, setUserId] = useState('')
  const [deviceId, setDeviceId] = useState('')
  const [token, setToken] = useState('')
  const [platform, setPlatform] = useState('android')
  const [provider, setProvider] = useState('fcm')
  const [appVersion, setAppVersion] = useState('')
  const [voipToken, setVoipToken] = useState('')
  const [validationError, setValidationError] = useState(null)

  const payload = useMemo(() => {
    const obj = {
      user_id: userId.trim(),
      token: token.trim(),
      platform,
      provider,
    }
    if (deviceId.trim()) obj.device_id = deviceId.trim()
    if (appVersion.trim()) obj.app_version = appVersion.trim()
    if (voipToken.trim()) obj.voip_token = voipToken.trim()
    return obj
  }, [userId, deviceId, token, platform, provider, appVersion, voipToken])

  async function handleSubmit(e) {
    e.preventDefault()
    if (!userId.trim() || !token.trim()) {
      setValidationError('User ID and Device Token are required.')
      return
    }
    setValidationError(null)

    await onExecute(payload)
  }

  return (
    <div className="space-y-5">
      <Card>
      <CardHeader>
        <CardTitle>Register Device Token</CardTitle>
        <CardDescription>
          Send <code className="font-mono">POST /v1/tokens</code> to register or refresh a device token.
        </CardDescription>
      </CardHeader>
      <CardContent>
        <form onSubmit={handleSubmit} className="space-y-4">
          <div className="grid gap-4 sm:grid-cols-2">
            <div>
              <Label htmlFor="reg-user-id" required>User ID</Label>
              <Input
                id="reg-user-id"
                placeholder="alice"
                value={userId}
                onChange={(e) => setUserId(e.target.value)}
              />
              <p className="mt-1 text-xs text-slate-500">The application user this device belongs to.</p>
            </div>
            <div>
              <Label htmlFor="reg-device-id" hint="Optional">Device ID</Label>
              <Input
                id="reg-device-id"
                placeholder="device-1"
                value={deviceId}
                onChange={(e) => setDeviceId(e.target.value)}
              />
              <p className="mt-1 text-xs text-slate-500">A unique identifier for this device.</p>
            </div>
          </div>

          <div>
            <Label htmlFor="reg-device-token" required>Device Token</Label>
            <Input
              id="reg-device-token"
              placeholder="FCM or PushKit token"
              value={token}
              onChange={(e) => setToken(e.target.value)}
            />
            <p className="mt-1 text-xs text-slate-500">The device&apos;s FCM or APNs token.</p>
          </div>

          <div className="grid gap-4 sm:grid-cols-3">
            <div>
              <Label htmlFor="reg-platform">Platform</Label>
              <Select
                id="reg-platform"
                value={platform}
                onChange={(e) => setPlatform(e.target.value)}
              >
                {PLATFORMS.map((pl) => (
                  <option key={pl} value={pl}>
                    {pl}
                  </option>
                ))}
              </Select>
              <p className="mt-1 text-xs text-slate-500">The device platform.</p>
            </div>
            <div>
              <Label htmlFor="reg-provider">Provider</Label>
              <Select
                id="reg-provider"
                value={provider}
                onChange={(e) => setProvider(e.target.value)}
              >
                {PROVIDERS.map((p) => (
                  <option key={p} value={p}>
                    {p}
                  </option>
                ))}
              </Select>
              <p className="mt-1 text-xs text-slate-500">The push provider used by this device.</p>
            </div>
            <div>
              <Label htmlFor="reg-app-version" hint="Optional">App Version</Label>
              <Input
                id="reg-app-version"
                placeholder="1.0.0"
                value={appVersion}
                onChange={(e) => setAppVersion(e.target.value)}
              />
            </div>
          </div>

          <div>
            <Label htmlFor="reg-voip-token" hint="Optional iOS PushKit token">VoIP Token</Label>
            <Input
              id="reg-voip-token"
              placeholder="Optional PushKit token registered alongside"
              value={voipToken}
              onChange={(e) => setVoipToken(e.target.value)}
            />
          </div>

          {validationError ? (
            <Alert variant="warning" title="Validation error">
              {validationError}
            </Alert>
          ) : null}

          <div className="flex justify-end">
            <Button type="submit" disabled={executing}>
              <Play className="h-4 w-4" />
              {executing ? 'Executing…' : 'Execute POST /v1/tokens'}
            </Button>
          </div>
        </form>
      </CardContent>
      </Card>

      <Card>
        <CardHeader>
          <CardTitle>Generated JSON Preview</CardTitle>
          <CardDescription>
            Read-only payload for <code className="font-mono">POST /v1/tokens</code>
          </CardDescription>
        </CardHeader>
        <CardContent>
          <HighlightedCode value={payload} mode="json" maxHeight="max-h-72" />
        </CardContent>
      </Card>
    </div>
  )
}

export function UnregisterTokenForm({ executing, onExecute }) {
  const [userId, setUserId] = useState('')
  const [token, setToken] = useState('')
  const [validationError, setValidationError] = useState(null)

  async function handleSubmit(e) {
    e.preventDefault()
    if (!userId.trim() || !token.trim()) {
      setValidationError('User ID and Device Token are required.')
      return
    }
    setValidationError(null)

    await onExecute({
      user_id: userId.trim(),
      token: token.trim(),
    })
  }

  return (
    <Card>
      <CardHeader>
        <CardTitle>Unregister Device Token</CardTitle>
        <CardDescription>
          Send <code className="font-mono">DELETE /v1/tokens</code> to unregister the specified token associated with the user.
        </CardDescription>
      </CardHeader>
      <CardContent>
        <form onSubmit={handleSubmit} className="space-y-4">
          <div>
            <Label htmlFor="unreg-user-id" required>User ID</Label>
            <Input
              id="unreg-user-id"
              placeholder="alice"
              value={userId}
              onChange={(e) => setUserId(e.target.value)}
            />
            <p className="mt-1 text-xs text-slate-500">The application user this device belongs to.</p>
          </div>

          <div>
            <Label htmlFor="unreg-device-token" required>Device Token</Label>
            <Input
              id="unreg-device-token"
              placeholder="Device token to remove"
              value={token}
              onChange={(e) => setToken(e.target.value)}
            />
            <p className="mt-1 text-xs text-slate-500">The registered device token to unregister.</p>
          </div>

          {validationError ? (
            <Alert variant="warning" title="Validation error">
              {validationError}
            </Alert>
          ) : null}

          <div className="flex justify-end">
            <Button type="submit" variant="danger" disabled={executing}>
              <Play className="h-4 w-4" />
              {executing ? 'Executing…' : 'Execute DELETE /v1/tokens'}
            </Button>
          </div>
        </form>
      </CardContent>
    </Card>
  )
}
