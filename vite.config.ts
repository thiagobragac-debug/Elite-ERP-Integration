import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';
import { VitePWA } from 'vite-plugin-pwa';
import { visualizer } from 'rollup-plugin-visualizer';
import { sentryVitePlugin } from '@sentry/vite-plugin';
import type { PluginOption } from 'vite';
import path from 'path';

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
      // LGPD art. 41: sem canal do titular, a Política de Privacidade sairia sem contato. Build de produção exige.
      name: 'exige-email-privacidade',
      configResolved(config) {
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
        name: 'Tauze ERP - Sistema de Gestão Agropecuária',
        short_name: 'Tauze ERP',
        description: 'Sistema de Gestão SaaS Agropecuária com suporte offline',
        start_url: '/',
        scope: '/',
        display: 'standalone',
        background_color: '#05080f',
        theme_color: '#27a376',
        orientation: 'any',

        // Comprehensive icon set for all platforms
        // NOTE: Create pwa-192x192.png and pwa-512x512.png icons for full PWA support
        // See docs/PWA_ASSETS_TODO.md for detailed instructions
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
            name: 'Dashboard',
            short_name: 'Dashboard',
            description: 'Visualizar dashboard executivo',
            url: '/',
            icons: [{ src: 'favicon.svg', sizes: 'any', type: 'image/svg+xml' }],
          },
          {
            name: 'Animais',
            short_name: 'Animais',
            description: 'Gerenciar rebanho',
            url: '/pecuaria/animais',
            icons: [{ src: 'favicon.svg', sizes: 'any', type: 'image/svg+xml' }],
          },
          {
            name: 'Financeiro',
            short_name: 'Financeiro',
            description: 'Contas a pagar e receber',
            url: '/financeiro/contas-pagar',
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
