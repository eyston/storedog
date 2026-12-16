import { datadogRum } from '@datadog/browser-rum'

const applicationId = process.env.NEXT_PUBLIC_DD_APPLICATION_ID
const clientToken = process.env.NEXT_PUBLIC_DD_CLIENT_TOKEN

export function initRum() {
  if (typeof window !== 'undefined' && !datadogRum.getInitConfiguration()) {
    if (applicationId && clientToken) {
      datadogRum.init({
        applicationId,
        clientToken,
        site: 'datadoghq.com',
        service: 'storedog-browser',
        env: process.env.NEXT_PUBLIC_DD_ENV,
        version: process.env.NEXT_PUBLIC_DD_VERSION,
        sessionSampleRate: 100,
        sessionReplaySampleRate: 0,
        defaultPrivacyLevel: 'mask',
        allowedTracingUrls: [window.location.origin + '/'],
      })
    } else {
      console.warn('Storedog RUM disabled. Set both public Datadog browser credentials.')
    }
  }
}
