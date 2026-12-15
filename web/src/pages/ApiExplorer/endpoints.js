export const API_ENDPOINTS = [
  {
    id: 'GET /health',
    route: '/api-explorer/health',
    method: 'GET',
    path: '/health',
    category: 'System',
    description: 'Check gateway health and component status',
    responseType: 'json',
  },
  {
    id: 'GET /metrics',
    route: '/api-explorer/metrics',
    method: 'GET',
    path: '/metrics',
    category: 'Observability',
    description: 'View Prometheus metrics',
    responseType: 'text',
  },
  {
    id: 'POST /v1/events',
    route: '/api-explorer/events',
    method: 'POST',
    path: '/v1/events',
    category: 'Notifications',
    description: 'Send push notifications',
    responseType: 'json',
  },
  {
    id: 'POST /v1/tokens',
    route: '/api-explorer/tokens/register',
    method: 'POST',
    path: '/v1/tokens',
    category: 'Tokens',
    description: 'Register or refresh a device token',
    responseType: 'json',
  },
  {
    id: 'DELETE /v1/tokens',
    route: '/api-explorer/tokens/unregister',
    method: 'DELETE',
    path: '/v1/tokens',
    category: 'Tokens',
    description: 'Unregister a device token',
    responseType: 'json',
  },
]

export function methodBadgeVariant(method) {
  switch (method) {
    case 'GET':
      return 'info'
    case 'POST':
      return 'success'
    case 'DELETE':
      return 'danger'
    default:
      return 'neutral'
  }
}
