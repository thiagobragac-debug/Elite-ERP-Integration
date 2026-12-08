# Publicação do front no Cloudflare Pages

O Tauze é uma SPA Vite/React (PWA). Banco, login e funções ficam no Supabase
(projeto `nmirpozhgcoabcjwgvqk`, região **sa-east-1 / São Paulo**). A hospedagem só serve arquivos
estáticos; nenhuma chave secreta vai para o front.

Arquivos de apoio já no projeto (copiados para a raiz do `dist` pelo Vite):

- `public/_redirects`: rotas da SPA caem no `index.html`.
- `public/_headers`: cache (assets imutáveis; `sw.js` e `index.html` sempre revalidados) e segurança básica.
- `.node-version`: Node 20 (mesma versão da CI).

## 1. Variáveis de ambiente (Build)

Configure em _Settings → Environment variables_ (Production e Preview):

| Variável                              | Valor                                                  |
| ------------------------------------- | ------------------------------------------------------ |
| `VITE_SUPABASE_URL`                   | `https://nmirpozhgcoabcjwgvqk.supabase.co`             |
| `VITE_SUPABASE_ANON_KEY`              | a **publishable key** (`sb_publishable_…`) do projeto  |
| `VITE_VAPID_PUBLIC_KEY`               | chave pública VAPID do push (a mesma do `.env` local)  |
| `VITE_STRIPE_PUBLISHABLE_KEY`         | só quando o checkout do Stripe for usado (`pk_live_…`) |
| `VITE_SENTRY_DSN`, `VITE_POSTHOG_KEY` | opcionais                                              |

Nunca configure aqui `service_role`, `sb_secret_…`, chave privada VAPID ou chaves secretas de gateway.
Elas vivem só nos _secrets_ das funções do Supabase.

## 2. Duas formas de publicar

### A) Sem GitHub (upload direto, pelo seu computador)

```powershell
npm ci
npm run build
npx wrangler login
npx wrangler pages project create tauze-erp --production-branch main
npx wrangler pages deploy dist --project-name tauze-erp
```

As variáveis `VITE_*` são lidas no momento do `npm run build`: coloque-as no `.env` local (ou
`.env.production`) antes de gerar o `dist`.

### B) Com GitHub (deploy automático a cada push)

No painel: _Workers & Pages → Create → Pages → Connect to Git_.

- Build command: `npm ci && npm run build`
- Build output directory: `dist`
- Root directory: (vazio)
- Variável `NODE_VERSION=20` (opcional; o `.node-version` já indica).

## 3. Domínio próprio

O DNS de `tauzeclass.com.br` fica no Registro.br. Use um **subdomínio** (ex.: `app.tauzeclass.com.br`):

1. No projeto Pages: _Custom domains → Set up a custom domain_ e informe `app.tauzeclass.com.br`.
2. No Registro.br, crie um registro **CNAME** `app` apontando para `tauze-erp.pages.dev` (o Pages mostra o alvo exato).
3. Aguarde o certificado HTTPS ser emitido (alguns minutos).

## 4. Ajustes obrigatórios no Supabase (senão o login falha no domínio novo)

_Authentication → URL Configuration_:

- **Site URL:** `https://app.tauzeclass.com.br`
- **Redirect URLs:** `https://app.tauzeclass.com.br/**` (e o `*.pages.dev` do Preview, se for usar)

Webhooks dos gateways (Stripe/Asaas/Pagar.me) apontam para as **funções do Supabase**, não para o front;
não mudam com a hospedagem.

## 5. Checklist depois do primeiro deploy

1. Abrir a URL, entrar com um usuário (incluindo o fluxo de MFA).
2. Abrir direto `https://app…/mercado` e dar F5: deve carregar (prova do `_redirects`).
3. Conferir os cabeçalhos:
   ```powershell
   curl.exe -sI https://app.tauzeclass.com.br/sw.js | findstr /i "cache-control"
   curl.exe -sI https://app.tauzeclass.com.br/ | findstr /i "cache-control x-content"
   ```
   `sw.js` e `/` devem vir com `no-cache`; arquivos em `/assets/` com `immutable`.
4. DevTools → Application → Service Workers: o `sw.js` deve estar ativo.
5. Mercado → Alertas de preço → **Ativar** notificações (requer HTTPS; confirma o push de ponta a ponta).
6. Checkout de teste (só com chaves de teste dos gateways nos secrets do Supabase).

## 6. Rollback

_Workers & Pages → projeto → Deployments_: cada deploy fica guardado; use _Rollback to this deployment_
no último que funcionava. O Supabase (banco/funções) é independente do front.

## 7. Limites e evolução

- Estáticos no plano gratuito: sem cobrança por banda; confira no painel os limites atuais de builds/mês.
- O gargalo para produção com clientes pagantes costuma ser o **plano do Supabase** (o gratuito pausa por
  inatividade): planeje o Pro antes de operar com clientes.
- Endurecimento futuro: CSP em modo `Content-Security-Policy-Report-Only` e depois em bloqueio, depois de
  mapear os domínios usados (Supabase, Stripe, mapas, Sentry, PostHog).
- Se precisar de back-end próprio: Google Cloud Run ou Fly.io (ambos com região em São Paulo).
