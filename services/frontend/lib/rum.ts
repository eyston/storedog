import { datadogRum } from '@datadog/browser-rum'

export function initRum() {
  const clientToken = process.env.NEXT_PUBLIC_DD_RUM_CLIENT_TOKEN
  if (typeof window === 'undefined' || !clientToken) return

  datadogRum.init({
    applicationId: '01b8c911-cc43-4f28-a136-62e1e05a0e0a',
    clientToken,
    site: 'datadoghq.com',
    service: 'storedog-browser',
    env: process.env.NEXT_PUBLIC_DD_ENV,
    version: process.env.NEXT_PUBLIC_DD_VERSION,
    sessionSampleRate: 100,
    sessionReplaySampleRate: 0,
    trackUserInteractions: true,
    defaultPrivacyLevel: 'mask',
    allowedTracingUrls: [
      (url) => new URL(url, window.location.href).origin === window.location.origin,
    ],
  })
}
