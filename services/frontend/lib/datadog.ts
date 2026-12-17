import { datadogLogs } from '@datadog/browser-logs'
import { datadogRum } from '@datadog/browser-rum'
import Router from 'next/router'

// Datadog Real User Monitoring and browser log collection.
// https://docs.datadoghq.com/real_user_monitoring/application_monitoring/browser/setup/client/
//
// NEXT_PUBLIC_* values are inlined when `next build` runs, which happens when the
// container starts (`npm run prod`). DD_RUM_SERVICE, DD_RUM_ENV and DD_RUM_VERSION are
// mapped from the server's DD_SERVICE, DD_ENV and DD_VERSION in next.config.js so the
// browser and server report the same service, environment and version.
const applicationId = process.env.NEXT_PUBLIC_DD_RUM_APPLICATION_ID
const clientToken = process.env.NEXT_PUBLIC_DD_RUM_CLIENT_TOKEN
const site = process.env.NEXT_PUBLIC_DD_SITE || 'datadoghq.com'
const service = process.env.DD_RUM_SERVICE || 'store-frontend'
const env = process.env.DD_RUM_ENV || undefined
const version = process.env.DD_RUM_VERSION || undefined

let started = false

// Name views after the Pages Router route (for example `/products/[slug]`) instead of
// the URL, so every product page is grouped under one view.
const currentRoute = (): string =>
  (window as any).__NEXT_DATA__?.page || window.location.pathname

export function initDatadogBrowser(): void {
  if (started || typeof window === 'undefined') return
  started = true

  if (!applicationId || !clientToken) return

  datadogRum.init({
    applicationId,
    clientToken,
    site,
    service,
    env,
    version,
    sessionSampleRate: 100,
    sessionReplaySampleRate: 20,
    defaultPrivacyLevel: 'mask',
    trackUserInteractions: true,
    trackResources: true,
    trackLongTasks: true,
    trackViewsManually: true,
    // Requests to this origin (Next.js API routes and /services/* behind Nginx) carry
    // trace headers, which links RUM resources to backend APM traces.
    allowedTracingUrls: [
      (url: string) => new URL(url, window.location.href).origin === window.location.origin,
    ],
  })

  datadogLogs.init({
    clientToken,
    site,
    service,
    env,
    version,
    forwardErrorsToLogs: true,
    sessionSampleRate: 100,
  })

  let currentPath = window.location.pathname
  datadogRum.startView({ name: currentRoute() })

  Router.events.on('routeChangeComplete', (url: string) => {
    const path = new URL(url, window.location.origin).pathname
    if (path === currentPath) return
    currentPath = path
    datadogRum.startView({ name: Router.pathname })
  })
}
