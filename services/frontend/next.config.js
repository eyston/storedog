module.exports = {
  // Expose the server's Datadog unified service tags to the browser RUM SDK (lib/datadog.ts).
  env: {
    DD_RUM_SERVICE: process.env.DD_SERVICE || 'store-frontend',
    DD_RUM_ENV: process.env.DD_ENV || '',
    DD_RUM_VERSION: process.env.DD_VERSION || '',
  },
  productionBrowserSourceMaps: true,
  eslint: {
    // Warning: This allows production builds to successfully complete even if
    // your project has ESLint errors.
    ignoreDuringBuilds: true,
  },
  typescript: {
    ignoreBuildErrors: true,
  },
  images: {
    domains: [process.env.NEXT_PUBLIC_SPREE_ALLOWED_IMAGE_DOMAIN],
  },
  webpack: (
    config,
    { buildId, dev, isServer, defaultLoaders, nextRuntime, webpack }
  ) => {
    const externals = [
      // required if you encounter graphql errors during the build step
      'graphql/language/visitor',
      'graphql/language/printer',
      'graphql/utilities',
    ]
    config.externals.push(...externals)
    return config
  },
}
