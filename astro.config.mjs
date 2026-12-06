import { defineConfig } from 'astro/config'

export default defineConfig({
  site: 'https://zond.s26.dev',
  server: { port: 5191, host: true },
  devToolbar: { enabled: false },
})
