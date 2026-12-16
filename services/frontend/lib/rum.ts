import { datadogRum } from '@datadog/browser-rum'

export function initBrowserRum() {
  const applicationId = process.env.NEXT_PUBLIC_DD_RUM_APPLICATION_ID
  const clientToken = process.env.NEXT_PUBLIC_DD_RUM_CLIENT_TOKEN

  if (typeof window === 'undefined' || datadogRum.getInitConfiguration()) return
  if (!applicationId && !clientToken) return
  if (!applicationId || !clientToken) {
    console.error('Browser RUM requires both DD_RUM_APPLICATION_ID and DD_RUM_CLIENT_TOKEN.')
    return
  }

  datadogRum.init({
    applicationId,
    clientToken,
    site: process.env.NEXT_PUBLIC_DD_SITE,
    env: process.env.NEXT_PUBLIC_DD_ENV,
    version: process.env.NEXT_PUBLIC_DD_VERSION,
    service: 'storedog-frontend',
    sessionSampleRate: 100,
    sessionReplaySampleRate: 0,
    defaultPrivacyLevel: 'mask',
    allowedTracingUrls: [window.location.origin + '/services/', window.location.origin + '/api/'],
  })
}
