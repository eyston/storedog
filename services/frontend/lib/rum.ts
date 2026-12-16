import { datadogRum } from '@datadog/browser-rum'

if (typeof window !== 'undefined') {
  const applicationId = process.env.NEXT_PUBLIC_DD_APPLICATION_ID
  const clientToken = process.env.NEXT_PUBLIC_DD_CLIENT_TOKEN
  if (!applicationId || !clientToken) {
    console.warn('Storedog RUM disabled. Set the browser application ID and client token before next build.')
  } else {
    datadogRum.init({
      applicationId,
      clientToken,
      site: 'datadoghq.com',
      service: 'frontend',
      env: process.env.NEXT_PUBLIC_DD_ENV,
      version: process.env.NEXT_PUBLIC_DD_VERSION,
      sessionSampleRate: 100,
      sessionReplaySampleRate: 0,
      defaultPrivacyLevel: 'mask',
      allowedTracingUrls: [(url) => new URL(url, window.location.href).origin === window.location.origin],
    })
  }
}
