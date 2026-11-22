import type { NextConfig } from "next";

const nextConfig: NextConfig = {
  distDir: process.env.STRIPE_DEMO_ENABLED === "true" ? ".next-stripe-demo" : ".next",
  allowedDevOrigins: ["127.0.0.1"],
  /* config options here */
  cacheComponents: true,
  partialPrefetching: true,
  turbopack: {
    rules: {
      "*.css": {
        loaders: ["@tailwindcss/turbopack"],
        as: "*.css",
      },
    },
  },
};

export default nextConfig;
