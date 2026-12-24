import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';
import { VitePWA } from 'vite-plugin-pwa';
import { visualizer } from 'rollup-plugin-visualizer';
import { sentryVitePlugin } from '@sentry/vite-plugin';
import type { PluginOption } from 'vite';
import path from 'path';
import fs from 'fs';

// https://vite.dev/config/
export default defineConfig({
  resolve: {
    alias: {
      '@': path.resolve(__dirname, './src'),
    },
  },
  plugins: [
    react(),
    {
      // LAN-15: URL canônica, og:url, imagem Open Graph absoluta e sitemap dependem do domínio público.
      // Defina VITE_SITE_URL (ex.: https://www.seudominio.com.br) no build de produção. Sem ele, o que exige URL
      // absoluta (canonical, og:url, sitemap) é omitido e a imagem fica relativa, como antes.
      name: 'seo-url-publica',
      transformIndexHtml(html) {
        const base = String(process.env.VITE_SITE_URL ?? '')
          .trim()
          .replace(/\/+$/, '');
        const abs = (p: string) => (base ? `${base}${p}` : p);
        const extra = base
          ? `    <link rel="canonical" href="${base}/" />\n    <meta property="og:url" content="${base}/" />\n`
          : '';
        return html
          .replace(/%SITE_ABS:(\/[^%]*)%/g, (_m, p: string) => abs(p))
          .replace('<!-- SEO-URL -->', extra);
      },
      writeBundle(opts) {
        // robots.txt vem de public/; acrescenta a linha Sitemap (precisa de URL absoluta) na cópia do build.
        const base = String(process.env.VITE_SITE_URL ?? '')
          .trim()
          .replace(/\/+$/, '');
        const dir = opts.dir;
        if (!base || !dir) {
          return;
        }
        const robots = path.join(dir, 'robots.txt');
        if (fs.existsSync(robots)) {
          fs.appendFileSync(robots, `\nSitemap: ${base}/sitemap.xml\n`);
        }
      },
      generateBundle() {
        const base = String(process.env.VITE_SITE_URL ?? '')
          .trim()
          .replace(/\/+$/, '');
        if (!base) {
          return;
        }
        const urls = ['/', '/termos', '/privacidade', '/cadastro'];
        this.emitFile({
          type: 'asset',
          fileName: 'sitemap.xml',
          source: `<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n${urls.map((u) => `  <url><loc>${base}${u}</loc></url>`).join('\n')}\n</urlset>\n`,
        });
      },
    },
    {
      // LGPD art. 41: sem canal do titular, a Política de Privacidade sairia sem contato. Build de produção exige.
      name: 'exige-email-privacidade',
      configResolved(config) {
        if (config.command === 'build' && !process.env.VITE_SITE_URL?.trim()) {
          config.logger.warn(
            'VITE_SITE_URL não definido: a página sai sem endereço canônico, sem sitemap e sem imagem ao ser compartilhada.'
          );
        }
        if (
          config.command === 'build' &&
          config.mode === 'production' &&
          !String(config.env.VITE_PRIVACY_EMAIL ?? '').trim()
        ) {
          throw new Error(
            'VITE_PRIVACY_EMAIL não definido: informe o e-mail do encarregado (LGPD) antes de gerar o build de produção.'
          );
        }
      },
    },
    VitePWA({
      // 'prompt': o service worker novo espera e o usuário escolhe quando atualizar (ver src/lib/pwaUpdate.tsx)
      registerType: 'prompt',
      injectRegister: false, // registro manual em src/lib/pwaUpdate.tsx
      strategies: 'injectManifest',
      srcDir: 'src',
      filename: 'sw.ts',
      devOptions: {
        enabled: false, // Enable in dev to test SW behavior
        type: 'module',
      },
      injectManifest: {
        globPatterns: ['**/*.{js,css,html,ico,png,svg,woff2}'],
        maximumFileSizeToCacheInBytes: 5 * 1024 * 1024, // 5 MB
      },

      manifest: {
        name: 'Tauze ERP',
        short_name: 'Tauze ERP',
        description: 'Gestão de gado de corte, do curral ao caixa',
        start_url: '/',
        scope: '/',
        display: 'standalone',
        background_color: '#030711',
        theme_color: '#030711',
        orientation: 'any',

        icons: [
          {
            src: 'favicon.svg',
            sizes: 'any',
            type: 'image/svg+xml',
            purpose: 'any',
          },
          {
            src: 'pwa-192x192.png',
            sizes: '192x192',
            type: 'image/png',
            purpose: 'any maskable',
          },
          {
            src: 'pwa-512x512.png',
            sizes: '512x512',
            type: 'image/png',
            purpose: 'any maskable',
          },
        ],

        // Enhanced PWA features
        categories: ['business', 'productivity', 'agriculture'],
        shortcuts: [
          {
            name: 'Pesagem',
            short_name: 'Pesagem',
            description: 'Pesar animais',
            url: '/bovinocultura/pesagem',
            icons: [{ src: 'favicon.svg', sizes: 'any', type: 'image/svg+xml' }],
          },
          {
            name: 'Modo Campo',
            short_name: 'Campo',
            description: 'Lançar o manejo, com ou sem sinal',
            url: '/bovinocultura/campo',
            icons: [{ src: 'favicon.svg', sizes: 'any', type: 'image/svg+xml' }],
          },
          {
            name: 'Contas a pagar',
            short_name: 'A pagar',
            description: 'Contas a pagar',
            url: '/financeiro/pagar',
            icons: [{ src: 'favicon.svg', sizes: 'any', type: 'image/svg+xml' }],
          },
        ],
      },
    }),
    // Bundle analyzer - only when ANALYZE=true environment variable is set
    ...(process.env.ANALYZE
      ? [
          visualizer({
            filename: 'dist/stats.html',
            open: true,
            gzipSize: true,
            brotliSize: true,
            template: 'treemap', // 'sunburst', 'treemap', 'network'
          }) as PluginOption,
        ]
      : []),

    // Sentry integration for release tracking and source maps
    // Only enabled in production builds with source maps
    ...(process.env.VITE_SENTRY_AUTH_TOKEN
      ? [
          sentryVitePlugin({
            org: process.env.SENTRY_ORG,
            project: process.env.SENTRY_PROJECT,
            authToken: process.env.VITE_SENTRY_AUTH_TOKEN,

            // Upload source maps to Sentry
            sourcemaps: {
              assets: './dist/**',
              ignore: ['node_modules/**'],
              filesToDeleteAfterUpload: ['./dist/**/*.map'],
            },

            // Release configuration
            release: {
              name: process.env.VITE_SENTRY_RELEASE || process.env.GITHUB_SHA || 'development',
              deploy: {
                env: process.env.VITE_ENVIRONMENT || 'production',
              },
            },

            // Disable during development
            disable: !process.env.CI,
          }) as PluginOption,
        ]
      : []),
  ],
  build: {
    // Otimizações de build
    target: 'es2020',
    minify: 'esbuild',
    cssMinify: true,
    // Enable source maps for production to support Sentry error tracking
    sourcemap: process.env.CI ? true : false,
    rollupOptions: {
      output: {
        // Só vendors estáveis (cache de longo prazo). Páginas NÃO entram aqui:
        // elas se dividem sozinhas pelos React.lazy das rotas. Agrupar páginas
        // por pasta (pages-admin etc.) arrastava recharts/jsPDF/XLSX/Stripe
        // para dentro de um chunk de 3,4 MB pré-carregado já na tela de login.
        // Casamos o caminho EXATO do pacote: includes('react') pegava também
        // lucide-react, @sentry/react, react-leaflet, @tanstack/react-query...
        manualChunks: (id: string) => {
          if (!id.includes('node_modules')) return undefined;
          const norm = id.split('\\').join('/');
          const pkg = (name: string) => norm.includes('/node_modules/' + name + '/');
          if (pkg('react') || pkg('react-dom') || pkg('scheduler')) return 'vendor-react';
          if (pkg('react-router') || pkg('react-router-dom')) return 'vendor-router';
          if (pkg('@supabase')) return 'vendor-supabase';
          if (pkg('@tanstack')) return 'vendor-query';
          return undefined;
        },
      },
    },
    chunkSizeWarningLimit: 600, // Avisar se chunks > 600KB
  },
  server: {
    host: true,
    port: 5173,
    // Hot reload otimizado
    hmr: {
      overlay: true,
    },
  },
});
