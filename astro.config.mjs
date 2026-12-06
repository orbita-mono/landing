import { defineConfig } from 'astro/config'

export default defineConfig({
  server: { port: 5191, host: true },
  devToolbar: { enabled: false },
})
