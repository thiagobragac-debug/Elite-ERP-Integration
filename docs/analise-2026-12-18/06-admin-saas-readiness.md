# 06 – Admin / SaaS readiness (Tauze ERP)

Data: 2026-12-18. Escopo: Admin, Auth, Onboarding, Upgrade/cobrança, Legal/LGPD, RLS, edge functions, PWA/offline, observabilidade, limites de plano, multi-fazenda.
Método: leitura estática do código atual (`src`, `supabase/migrations`, `supabase/functions`, `.github`). Nenhum histórico/revisão anterior foi usado. Nenhum teste ao vivo e nenhum acesso ao banco vivo: tudo abaixo é "o que o código diz". Onde a conclusão depende do estado do banco, está marcado **[verificar no banco]**.

---

## 1. Visão do que existe (fato observado)

**Isolamento e RBAC no servidor (forte)**
- RLS ligada de forma dinâmica nas tabelas (loops `DO $$ ... ENABLE ROW LEVEL SECURITY`). Cruzando `CREATE TABLE` x `ENABLE RLS` nos arquivos, só 8 tabelas não aparecem literalmente, e todas são cobertas por loop (ex.: `20270406120000_pct12_reb32_etapa3_tabelas_do_rebanho.sql:29-36`, `20270105100000_pct22_estacao_matrizes_e_touros.sql:59-89`).
- Camadas por política: tenant (`auth_helpers.get_auth_tenant()`), fazenda (RESTRICTIVE `restricao_fazenda`, `20261224105000_pct05_restricao_por_fazenda.sql`), módulo de leitura (`20261221140000_pct04_leitura_exige_permissao_do_modulo.sql`, `20270406120000...`), sessão de suporte (`suporte_restringe_super_admin`, `20261221500000_pct03c_definer_sessao_suporte.sql`).
- `fn_pode_modulo(modulo, acao)` (última versão `20270324130000_pct37_plano_no_servidor.sql:7-135`) concentra: papel, perfil JSONB, trial vencido, status `somente_leitura/suspenso/cancelado`, módulo fora do plano (escrita), telas por plano (opt-in).
- Revogação em massa de EXECUTE para `anon` (`20270402300000`, `20270408200000`, `20270408500000`, `20270408600000_pct40b_default_privileges_sem_anon.sql`) e scripts de verificação (`scripts/verificar-anon-execute.cjs`, `scripts/verificar-funcoes-repo-banco.cjs`).
- Escalada de privilégio em `profiles/perfis_usuario` fechada (`20261206210000_fecha_escalada_privilegio_profiles.sql`); último admin protegido (`fn_outro_admin_ativo`, `20261221110000_conta_e_acesso_pct07.sql`).
- Alçadas no servidor para contas a pagar e pedidos de compra (`20261221130000`, `20261221700000_pct06_alcadas_no_servidor.sql`, `20261222100000_pct04d...`).
- Auditoria: `registrar_auditoria` carimba usuário/tenant, INSERT direto só do dono, ninguém apaga (`20270324100000_pct37_auditoria_admin.sql:99-115`), trigger nas tabelas de administração, retenção LGPD por job.

**Cobrança / ciclo de vida**
- Edge functions de assinatura exigem usuário logado + `fn_pode_modulo('admin_billing','write')` + mesmo tenant (`supabase/functions/_shared/exigir-admin-tenant.ts`). Preço calculado no servidor (`_shared/cobranca-edge.ts:253-292`), nunca vindo do corpo.
- Webhook único com verificação por gateway (Stripe assinatura, Asaas token, Pagar.me HMAC ou confirmação na API) e processamento idempotente em `fn_saas_processar_evento` (`saas-webhook-receiver/index.ts:63-170`).
- Trial 14 dias gravado (`tenants.trial_ends_at`, `20261222110000_pct02_trial_data_fim.sql`), cliente não consegue estender (`tenants_protege_colunas`), inadimplência `process_billing_status` diário (cron `20261222100000...:281`), retenção/purge (`saas-purge-tenants`, cron `20261222160000...:407`), export ZIP de portabilidade (`tenant-export`).
- Limites no servidor: animais (rebanho vivo, add-ons), fazendas, usuários, depósitos, produtos (`20261208180000`, `20261210120000`, `20261221110000`, `20261225100000`).
- Painel do dono do SaaS: planos, add-ons, campanhas/cupons, leads, saúde, broadcast, gateways, branding, acesso de suporte com motivo/prazo, auditoria global (`src/pages/Admin/SaaSAdminPanel/components/*`).
- LGPD: política com subprocessadores (`src/lib/legal.ts`), reaceite versionado (`ReaceiteTermos`, `registrar_aceite_termos`), "Meus dados", anonimização agendada, cookie consent antes de analytics (`LandingPage/components/CookieConsent.tsx`), Sentry com replay mascarado (`lib/sentry.ts:331-336`).
- Onboarding: cadastro -> `register_new_tenant` (força trial, plano pedido só como preferência) -> checklist de 7 passos (`components/Onboarding/passosDeImplantacao.ts`); importação de rebanho por RPC em blocos com limite do plano (`AnimalImportModal.tsx`, `rpc_importar_animais`), pesagens, saldo inicial de estoque, OFX.

---

## 2. Achados

Severidade: P0 = bloqueia venda/risco de incidente grave; P1 = corrigir antes de cobrar clientes reais; P2 = corrigir no primeiro trimestre; P3 = melhoria.

### ADM-01 (P1) – Políticas de segurança do tenant (MFA obrigatório, IP bloqueado, modo manutenção, sessão única, timeout) valem só na tela
- **Evidência:** A única imposição de MFA no banco é uma política RESTRICTIVE na tabela `tenants` (`20261221110000_conta_e_acesso_pct07.sql:441-443`, único uso de `is_aal2`/`usuario_exige_mfa` em todas as migrations). Nenhuma tabela de dados (animais, contas, vendas) exige AAL2. `check_ip_banned`, `maintenance_mode` e `enforce_single_session` são chamados só pelo cliente (`src/hooks/useSecurityEnforcer.tsx:46-78`); nenhuma política/`fn_pode_modulo` os consulta.
- **Impacto:** Admin que ativa "Exigir 2FA" acredita estar protegido, mas quem tem a senha (sem 2º fator) chama a REST/RPC direto com o JWT aal1 e lê/escreve tudo. IP banido e manutenção idem. Vira problema de venda para clientes que perguntam por 2FA obrigatório (e de confiança, pois a UI promete).
- **Correção:** (a) incluir `is_aal2()`/`usuario_exige_mfa()` em `fn_pode_modulo` (escrita e leitura) e numa política RESTRICTIVE genérica aplicada pelo mesmo loop que já cria `restricao_fazenda`; (b) mover IP ban e manutenção para `fn_pode_modulo` (ou claim no hook de token); (c) `enforce_single_session` revogar refresh tokens no servidor.
- **Aceite:** Com org `mfa_required=true`, token aal1 recebe 403/vazio em `animais`, `contas_pagar`, RPCs de escrita; token aal2 funciona. Teste SQL no repositório simulando ambos os JWT.

### ADM-02 (P1) – Bloqueio por tentativas de login contornável
- **Evidência:** `secure-login` só protege quem chama a função; o login do cliente chama a função, mas cai em `supabase.auth.signInWithPassword` direto se a função falhar (`src/contexts/AuthContext.tsx:128-149`) e o endpoint `/auth/v1/token` do Supabase continua aberto a qualquer script. Contadores em `failed_logins` nunca são consultados pelo GoTrue.
- **Impacto:** Credential stuffing/força bruta contra e-mails de clientes sem o bloqueio de 5 tentativas anunciado na aba Segurança; só os limites padrão do Supabase restam.
- **Correção:** habilitar CAPTCHA (Turnstile/hCaptcha) e rate limits no Auth do projeto; usar Auth Hook "password verification" (before sign-in) que consulte `failed_logins`; remover o fallback silencioso (ou ao menos registrar e alertar).
- **Aceite:** 6 tentativas erradas via `curl` direto ao `/auth/v1/token` retornam bloqueio; Sentry/saas_audit_logs mostra o evento.

### ADM-03 (P1) – Cadastro sem CAPTCHA, sem unicidade de documento: fazenda de trial infinito
- **Evidência:** `TenantRegistration.tsx` não coleta CNPJ/CPF (grep `cnpj|document` sem resultado relevante), `register_new_tenant` aceita `p_document` opcional (`20261222150000_pct02_cadastro_e_dados_de_cobranca.sql:172,180-186`), não há índice único em `tenants.document` (nenhum `UNIQUE` casando em migrations), não há CAPTCHA em `src`/`functions`.
- **Impacto:** abuso de trial (14 dias a cada e-mail descartável), spam de tenants, custo de infraestrutura e e-mails de boas-vindas; distorce métricas de conversão.
- **Correção:** CAPTCHA no signup; coletar CPF/CNPJ no 1º acesso (ou no wizard) com índice único parcial em `tenants.document` onde `status<>'cancelado'`; bloquear domínios descartáveis; limite de trials por documento/telefone/IP.
- **Aceite:** segundo cadastro com o mesmo CNPJ mostra "já existe conta, peça acesso ao administrador"; signup sem token CAPTCHA falha.

### ADM-04 (P2) – `register_new_tenant` não amarra `p_user_id` ao chamador
- **Evidência:** a função valida `auth.users.email = p_email` e que o usuário não tem tenant (`20261222150000...:156-163`) mas não compara `p_user_id` com `auth.uid()`.
- **Impacto:** qualquer usuário autenticado que conheça UUID+e-mail de uma conta sem empresa (convite aberto, cadastro Google pendente) pode criá-la como ADMIN de uma empresa nova em nome dela. Exploração difícil (precisa do UUID), mas é um furo de contrato.
- **Correção:** `IF auth.uid() IS DISTINCT FROM p_user_id THEN RAISE ...` (exceto service_role).
- **Aceite:** chamada com `p_user_id` alheio retorna 42501.

### ADM-05 (P2) – Admin delegado pode criar perfil com permissões que ele não tem (escalada lateral)
- **Evidência:** `check_saas_admin_profile_name` exige só `fn_pode_modulo('admin_users','write')` e impede editar o perfil que o próprio usa (`20261206210000_fecha_escalada_privilegio_profiles.sql:127-170`). `admin-invite-user` só confere que o perfil é do mesmo tenant (`supabase/functions/admin-invite-user/index.ts:124-134`); não há regra "não conceda o que você não tem".
- **Impacto:** um "gestor de usuários" (sem financeiro/billing) cria perfil com `all` e convida/associa um cúmplice; ele passa a ver todo o financeiro. Para clientes com segregação de funções é inaceitável.
- **Correção:** validar no trigger/RPC que as permissões do perfil criado/atribuído são subconjunto das do chamador (ADMIN/role exceto); idem para `fazendas_permitidas`.
- **Aceite:** usuário com `admin_users:write` sem `financeiro` não consegue gravar perfil com `financeiro` nem atribuí-lo.

### ADM-06 (P2) – Limites de plano falham aberto
- **Evidência:** triggers buscam `saas_plans WHERE name = tenants.plano`; sem linha => limite 0 => ilimitado (`20261208180000_limites_do_plano_e_trial_expirado_no_servidor.sql:42-51, 67-80`, `20261221110000...:98-116`). Plano "porteira" isento por nome (`ILIKE '%porteira%'`). Limites só em INSERT; reativar animal vendido para ativo (UPDATE) não é recontado (a função de limite roda em INSERT; ver `trigger_enforce_tenant_animal_limit`).
- **Impacto:** renomear um plano no painel ou erro de digitação no cadastro vira acesso ilimitado silencioso; vazamento de receita difícil de perceber.
- **Correção:** chave por `plan_id` (FK) em `tenants`; limite nulo/plano inexistente => bloquear + alerta; cobrir UPDATE de status que "volta" animal ao rebanho; relatório diário de tenants acima do limite.
- **Aceite:** tenant com `plano` inexistente não consegue inserir animais; renomear plano não altera limites.

### ADM-07 (P2) – Suspensão por inadimplência só bloqueia escrita; leitura continua no servidor
- **Evidência:** `fn_pode_modulo` nega apenas `v_acao <> 'read'` (`20270324130000...:36-45`) e exclui `admin_%`; o bloqueio total (`isLocked`) é só visual (`src/components/Layout/Layout.tsx:41-51`).
- **Impacto:** cliente "suspenso" continua exportando dados via API/Supabase client. Comercialmente pode ser desejado (leitura para regularizar), mas hoje o texto "Suspenso (acesso bloqueado)" (`components/Forms/TenantForm.tsx:319`) não corresponde ao servidor. Também `admin_*` (usuários, config) segue gravável com trial vencido/suspenso.
- **Correção:** decidir a política (somente_leitura = leitura; suspenso = nada, exceto billing/exportar) e aplicar na função; manter exceção só para `admin_billing` e exportação.
- **Aceite:** tenant `suspenso` recebe vazio/403 em tabelas de dados e continua acessando faturas.

### ADM-08 (P2) – Logout não limpa cache de API do Service Worker
- **Evidência:** `src/sw.ts:33-48` faz NetworkFirst em `/rest/` do Supabase com `cacheName: 'supabase-api'` (chave = URL, sem identidade do usuário, 5 min). `logout` só chama `signOut` (`AuthContext.tsx:166-171`); `caches.delete` existe apenas para fotos pendentes (`lib/photoSync.ts:199`). React Query também não é limpo.
- **Impacto:** em celular/computador de fazenda compartilhado, usuário B offline (ou rede lenta, 10 s de timeout) pode receber respostas em cache do usuário A nos 5 min seguintes. Janela curta, mas é vazamento entre usuários/tenants.
- **Correção:** no logout e em troca de organização: `caches.delete('supabase-api')`, `queryClient.clear()`, limpar `offline-cache-db`; ou incluir hash do JWT/tenant na chave (plugin `cacheKeyWillBeUsed`).
- **Aceite:** após logout/login com outro usuário, nenhuma resposta do usuário anterior é servida (teste Playwright offline).

### ADM-09 (P2) – Upload de fotos offline usa a chave anon como Bearer
- **Evidência:** `src/sw.ts:200-221` envia `Authorization: Bearer <anon key>` para `storage/v1/object/...`.
- **Impacto:** ou os uploads offline falham em silêncio (RLS de storage exige usuário) ou existe bucket com escrita para anon **[verificar no banco: políticas `storage.objects`]**. Nos dois casos é defeito: perda de foto de campo ou bucket aberto.
- **Correção:** o SW recebe o access_token do app (postMessage) ou delega o upload à página; nunca usar anon para escrita.
- **Aceite:** foto tirada offline sobe após reconectar com o usuário logado; bucket recusa anon.

### ADM-10 (P2) – Rotina de e-mails (trial/dunning) depende de agendador que não está no repositório
- **Evidência:** `notify` exige `x-cron-secret` e é chamada "por agendamento ... ou agendador externo" (`supabase/functions/notify/index.ts:5-6,96-97`); nenhum `cron.schedule`/`net.http_post` a agenda nas migrations (lista de jobs cron: cepea, aprovação, billing, purge, lgpd, quarentena). `notificacoes_pendentes` envia `fatura_atrasada` uma única vez por fatura (`NOT EXISTS ... notificacoes_enviadas`, `20270401100000_pct38...:884-920`) e só ao e-mail do tenant.
- **Impacto:** se o agendador não existir em produção, não há aviso de trial acabando nem cobrança atrasada: conversão e recuperação de receita caem. Lembrete único de atraso é pouco.
- **Correção:** versionar o `cron.schedule` da `notify` (com guarda para ambientes sem segredo); régua de cobrança (D+1, D+3, D+7, D+15); enviar também aos ADMIN do tenant; registrar bounce.
- **Aceite:** job visível em `cron.job`; trial_3_dias chega 3 dias antes; atraso gera 3+ lembretes.

### ADM-11 (P2) – CI não protege o que mais importa (RLS, migrations, E2E)
- **Evidência:** `.github/workflows/ci.yml`: E2E com `continue-on-error: true` (~linha 122), `npm audit` com `continue-on-error` (~linha 163); nenhum passo roda teste de isolamento/RLS ou aplica as 661 migrations em banco efêmero. `package.json:28` `"audit:rls": "node audit-rls.cjs"` aponta arquivo que não existe na raiz (está em `scripts/audit-rls.cjs`); `scripts/run-tenant-isolation-test.mjs` usa service key/anon do `.env`, nada automatizado. Existem duas árvores de migrations (`supabase/migrations` e `src/database/migrations`, esta com RLS templates antigos).
- **Impacto:** regressão de RLS/permissão só seria descoberta em produção; com ~160 tabelas é o maior risco de vazamento entre clientes.
- **Correção:** job com Postgres/Supabase local que aplica migrations, roda matriz "usuário A x tenant B x papel" nas tabelas (SELECT/INSERT/UPDATE/DELETE) e `verificar-anon-execute`; corrigir o script npm; remover/arquivar `src/database/migrations`; E2E bloqueante no staging.
- **Aceite:** PR que remove uma policy ou concede EXECUTE a anon falha no CI.

### ADM-12 (P2) – Importação de planilhas cobre só animais, pesagens e saldo de estoque
- **Evidência:** inputs de arquivo: `AnimalImportModal.tsx:510`, `ImportPesagensModal.tsx:189`, `SaldoInicialEstoque.tsx:250`, `BankReconciliation.tsx:587` (OFX), `MinhasCotacoesPanel.tsx:164`. Não há importação de parceiros (clientes/fornecedores), produtos/insumos, pastos, contas bancárias, contas a pagar/receber em aberto, maquinário.
- **Impacto:** "onboarding em minutos" falha para quem vem de planilha/outro ERP: cadastrar centenas de fornecedores e insumos à mão. O passo do checklist de estoque cita saldo inicial, mas o catálogo precisa existir antes.
- **Correção:** importador genérico (modelo + validação + prévia + desfazer) para parceiros, produtos, pastos e títulos em aberto, reaproveitando o padrão de blocos/limite do importador de animais.
- **Aceite:** planilha de 500 produtos e 200 parceiros importada em <2 min com relatório de erros por linha.

### ADM-13 (P2) – Termos sem identificação da contratada, SLA, preço/reembolso e foro
- **Evidência:** `src/pages/Legal/TermosDeUso.tsx:60` "foro a ser definido em contrato"; seção 6 "sem garantir funcionamento ininterrupto"; nenhuma razão social/CNPJ/endereço do Tauze (grep `CNPJ|razão` só em Política como dados coletados); `PRIVACY_CONTACT_EMAIL` fica nulo se `VITE_PRIVACY_EMAIL` não for definido (`lib/legal.ts:9-11`); comentário "conferir antes de publicar" nos subprocessadores.
- **Impacto:** contrato B2B vendável exige parte contratante, foro, SLA/janela de suporte, política de reembolso/arrependimento (produtor pessoa física pode invocar CDC), DPA (controlador x operador) e encarregado nomeado.
- **Correção:** completar textos com jurídico; publicar página de SLA/status; modelo de DPA para download; definir `VITE_PRIVACY_EMAIL` em produção e falhar o build se ausente.
- **Aceite:** termos mostram CNPJ, foro e canal do encarregado; build de produção quebra sem `VITE_PRIVACY_EMAIL`.

### ADM-14 (P2) – Alçadas só para contas a pagar e pedidos de compra
- **Evidência:** `fn_conta_pagar_enfileira_aprovacao` e alçada de compras (`20261221130000`, `20261221700000`, `20261222100000_pct04d`); nenhuma regra equivalente para desconto/preço abaixo da tabela em vendas, ajuste de inventário, baixa por morte/descarte de animais, estorno/cancelamento de venda, reabertura de período.
- **Impacto:** controles internos (fraude de estoque/rebanho, desconto) dependem de permissão, não de aprovação. Fazendas médias pedem "dupla assinatura" para morte e ajuste de estoque.
- **Correção:** generalizar o motor (`approval_rules.module`) com gatilhos para essas operações, configuráveis por valor/quantidade.
- **Aceite:** regra "baixa por morte > 3 animais exige aprovação" bloqueia a baixa até o aprovador agir.

### ADM-15 (P3) – Convite adiciona conta já existente a outra organização sem aceite
- **Evidência:** `admin-invite-user/index.ts` insere em `tenant_membros` de usuário que já tem login (`~linhas 182-215`, "acrescenta esta organização") sem confirmação do convidado, e retorna "já faz parte" (enumeração de e-mails por administradores).
- **Impacto:** poluição/phishing: usuário vê organização desconhecida no seletor; um admin consegue descobrir quais e-mails existem na plataforma.
- **Correção:** convite pendente com aceite explícito; mensagem uniforme.

### ADM-16 (P3) – Superfície de CORS, segredo de cron e dados em Sentry
- `Access-Control-Allow-Origin: *` em 8 arquivos de edge (`secure-login`, `admin-*`, `api-v1`, `notify`, `_shared/cobranca-edge.ts`); com Bearer (sem cookie) é risco baixo, mas restringir ao domínio do app.
- Segredos de cron comparados com `!==` (ex.: `notify/index.ts:97`, `saas-purge-tenants/index.ts:15-16`): usar comparação em tempo constante.
- `sentry.ts` envia e-mail do usuário (`setUserContext`, ~linha 169-180); a política cita "dados técnicos", ajustar texto ou enviar só id. O padrão de máscara `'rg'`/`'pan'`/`'pass'` (linhas ~62-100) faz `includes` e filtra campos legítimos (ex.: "origem", "target") – reduz utilidade do diagnóstico.

### ADM-17 (P3) – Sem i18n, sem status page, sem backup visível ao cliente
- Nenhuma biblioteca de i18n em `package.json`; tudo em pt-BR fixo (ok para Brasil; limita LatAm/Paraguai/Bolívia).
- Nenhum código/rota de página de status ou "último backup"; backup depende só do Supabase (PITR/plano) **[verificar contrato Supabase]**. Há export ZIP em memória de 95 MB no limite (`tenant-export/index.ts:32,205`): tenants grandes (fotos, anos de pesagens) podem estourar memória/limite e falhar.
- `pages-admin` pesado no build anterior (dist antigo de julho com 3,5 MB; configuração de chunks já mudou, reconferir com `npm run build`).

---

## 3. Checklist de prontidão para venda

| Item | Estado (pelo código) |
|---|---|
| Isolamento por tenant (RLS) | Sólido por desenho; falta prova automática em CI (ADM-11) |
| RBAC no servidor | Sim (fn_pode_modulo + políticas); sem regra "não conceder além do que tem" (ADM-05) |
| Alçadas/aprovação | Parcial: pagar e compras (ADM-14) |
| MFA / política de segurança | Só UI, exceto leitura de `tenants` (ADM-01) |
| Proteção de login | Contornável (ADM-02) |
| Anti-abuso no cadastro | Ausente (ADM-03) |
| Trial -> bloqueio -> inadimplência | Implementado no servidor (escrita); leitura aberta (ADM-07) |
| Limites de plano | Servidor, mas fail-open por nome (ADM-06) |
| Billing multi-gateway, webhook idempotente | Sim |
| NFS-e/recibo da mensalidade ao cliente | Não encontrado no código |
| Convite de usuários | Sim (edge function, limite de plano); aceite explícito ausente (ADM-15) |
| Importação de planilhas | Animais/pesagens/estoque; faltam catálogos e títulos (ADM-12) |
| Auditoria | Sim, imutável; cobre administração e vários módulos |
| LGPD (aceite versionado, export, anonimização, cookies) | Sim; faltam DPA, encarregado configurado, foro (ADM-13) |
| Termos/SLA/suporte | Texto incompleto; suporte por WhatsApp/e-mail via `AjudaPanel`; sem SLA/status (ADM-13/17) |
| Régua de e-mails (trial/cobrança) | Código pronto, agendamento não versionado (ADM-10) |
| PWA/offline | Fila por usuário ok (`offlineJobs.ts:324`); cache de API não limpo (ADM-08), foto offline suspeita (ADM-09) |
| Observabilidade | Sentry+PostHog com consentimento; sem alerta de negócio (limite estourado, webhook recusado) |
| CI/CD | Lint/tipos/testes ok; E2E e audit não bloqueiam; sem teste de RLS (ADM-11) |
| Backup/restore | Fora do produto; confirmar PITR e fazer teste de restauração |
| Métricas de produto (ativação, retenção) | PostHog + painel `AnalyticsTab`; falta funil de ativação definido (checklist de 7 passos como evento) |

---

## 4. Ideias de produto (vendáveis)

1. **Ativação medida:** emitir evento PostHog por passo do checklist de implantação e mostrar "dias até o 1º lote/1ª pesagem" no painel do dono; alerta para tenants parados no passo 2 por 3 dias (CS proativo).
2. **Dados de exemplo com 1 clique** (fazenda demo com 200 animais) no trial, apagável, para o produtor ver gráficos antes de importar.
3. **Importador assistido por IA/colunas:** mapeamento automático de cabeçalhos de planilhas comuns (Beefpoint, planilhas de ERP) com prévia e desfazer.
4. **Painel "Saúde da conta":** uso de animais/usuários/fazendas versus limite, com botão de add-on (reduz churn por bloqueio surpresa e gera upsell).
5. **Planos por perfil de operação:** cria/recria/engorda/confinamento com módulos pré-ligados; telas por plano no servidor ligadas por padrão para planos novos (hoje opt-in via `restringir_telas_no_servidor`).
6. **Portal do contador e do veterinário:** convite com perfil somente leitura por escopo (LCDPR, sanidade, GTA) e expiração automática.
7. **Dupla assinatura configurável** (ADM-14) como diferencial de governança para fazendas médias e fundos.
8. **Pós-venda:** motivo de cancelamento obrigatório (pesquisa de churn), oferta de pausa/downgrade antes de cancelar, NPS no dia 30, e NFS-e automática da mensalidade.
9. **Status page + SLA publicado + changelog dentro do app** (usa `ReaceiteTermos` para comunicar versões).
10. **Chave de API de escrita limitada** (hoje `api-v1` é somente leitura e 4 recursos: `supabase/functions/api-v1/index.ts:17-45`) para integrar balanças, ERPs de frigorífico e BI; webhooks de saída (animal pesado, título vencido).

---

## 5. Ordem sugerida de correção (para o Sonnet implementar)

1. ADM-01 e ADM-02 (segurança prometida e não imposta) + ADM-03 (anti-abuso).
2. ADM-11 (CI de RLS) antes de mexer em mais policies; depois ADM-05, ADM-04, ADM-06, ADM-07.
3. ADM-08/09 (offline), ADM-10 (cron do notify + régua).
4. ADM-12, ADM-13 (jurídico/comercial) e ADM-14.
5. P3 e ideias.
