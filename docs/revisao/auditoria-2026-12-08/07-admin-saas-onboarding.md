# 07 — Administração do cliente, plataforma SaaS, cobrança e primeiro dia

Auditoria somente leitura em 08/12/2026. Fontes: código em `C:\Saas\src`, `supabase/functions`, `supabase/migrations` e metadados do banco ligado (`information_schema`, `pg_policies`, `pg_proc`, `cron.job`). Nenhum dado de cliente foi lido. Nada foi executado no navegador.

Convenções:
- "Banco real" = conferido por metadados no projeto ligado, não só nos tipos gerados.
- "Confirmada no código" = a leitura do código e do esquema basta para afirmar. "Suspeita" = depende de configuração ou de dado que não li (ex.: linhas de `saas_plans`, configuração de e-mail do Supabase, versão implantada das Edge Functions).
- Toda migration nova: escrever idempotente, ensaiar em `BEGIN … ROLLBACK`, **nunca `supabase db push`**. A última migration do repositório é `20261217100000`; use nomes a partir de `20261218…`.
- As Edge Functions foram lidas do repositório. A versão implantada pode ser outra: reimplantar depois de corrigir.

## Resumo

**Nota de prontidão comercial: 3 / 10.**

1. A base técnica da administração do cliente é boa: permissão módulo × ação é imposta no servidor (`fn_pode_modulo` nas policies), limites de animais, usuários e fazendas são impostos por gatilho no banco, o convite de usuário cria login de verdade, a auditoria cobre 38 tabelas e há trava de período contábil e de rebanho.
2. O ciclo comercial não fecha em nenhum ponto: cadastro → teste → pagamento → cobrança → bloqueio → reativação.
3. O teste grátis nunca expira na tela (`tenant.plan` não existe), mas o servidor passa a recusar gravações depois de 14 dias. O cliente vê erros sem explicação, e a tela de "trial expirado" aponta para uma rota que não existe.
4. Trocar de plano grava o plano novo antes de qualquer pagamento e a função quebra ao gravar a fatura (coluna `payment_id` não existe). Resultado: plano pago de graça.
5. O webhook de pagamento consulta colunas que não existem, então nenhum pagamento é reconhecido. Existe um segundo webhook sem validação de assinatura que marca fatura como paga.
6. O checkout de cartão é simulado (Stripe "simula sucesso", chaves `pk_test` fixas, cliente Asaas fixo em sandbox).
7. Não existe motor de inadimplência no banco (função e cron ausentes). "Suspenso" é só uma sobreposição com botões sem ação.
8. Na administração do cliente faltam regras que o comprador vai testar na primeira semana: restrição por fazenda não é aplicada, a alçada é decidida no navegador, a aba Segurança não aplica nada no app do cliente e "Meu Perfil" é simulado.
9. O primeiro dia do pecuarista começa com MFA obrigatório por aplicativo autenticador, sem assistente de implantação e sem importação guiada.
10. A landing promete Open Finance, NF-e/CT-e/MDF-e, módulo agrícola, telemetria, app Android/iOS, offline total e exportação completa. Nada disso existe como prometido.

## Inventário de telas, modais e botões

Situação: **ok** / **com defeito** / **incompleto** / **decorativo**.

### Entrada e ciclo de vida

| Tela | Modal / ação | O que faz | Situação | Achado |
|---|---|---|---|---|
| `/cadastro` (`TenantRegistration.tsx`) | Criar conta (e-mail/senha) | `signUp` + RPC `register_new_tenant` (tenant, unidade matriz, "Fazenda Principal", perfil ADMIN, plano trial forçado) | incompleto (não pede CPF/CNPJ, telefone, UF; sem tela de "confirme seu e-mail") | SAAS-14 |
| `/cadastro` | Inscrever-se com Google | OAuth; cai no assistente `/onboarding` | incompleto (sem aceite de termos) | SAAS-14, ADM-13 |
| `/cadastro?plan=…` | Plano escolhido na landing | Vira só `tenants.settings.plano_preferido` | ok (corrigido em `20261208170000`) | — |
| `/onboarding` (`OnboardingWizard.tsx`) | 3 passos: documento, razão social, fazenda | RPC `create_initial_tenant_and_farm`; redireciona para `/dashboard` (rota inexistente) | incompleto | SAAS-15 |
| `/login` | Entrar | `signInWithPassword` direto; erro em inglês | com defeito (mensagem crua; `secure-login` não é usado) | ADM-03, UX-08 |
| `/login` | Esqueci minha senha | `resetPasswordForEmail` → `/definir-senha` | ok | — |
| `/definir-senha` | Salvar senha | `auth.updateUser`; exige só 8 caracteres | incompleto (ignora política do tenant) | ADM-03 |
| `/mfa-enroll` | Configurar / verificar TOTP | Obrigatório para ADMIN e SAAS_ADMIN, sem pular, sem códigos de recuperação | incompleto | SAAS-13 |
| `/select-role` | Entrar no ERP / Painel SaaS | Só super admin | ok | — |
| `TrialExpiredScreen` | Fazer Upgrade Agora | `navigate('/configuracoes/assinatura')` (rota inexistente) | com defeito | SAAS-05 |
| `Layout` | Aviso "expira em N dias" | Nunca aparece (`trialDaysLeft` sempre `null`) | com defeito | SAAS-05 |
| `BillingBanner` (lock) | REGULARIZAR AGORA / FALAR COM FINANCEIRO | Botões sem `onClick` | decorativo | SAAS-06 |
| `BillingBanner` (warning) | PAGAR AGORA | Sem `onClick`; depende de `tenant.plano_vencimento` (coluna inexistente) | decorativo | SAAS-06 |
| `/termos`, `/privacidade` | Páginas legais | Minuta; canal do titular não configurado | incompleto | ADM-13 |
| Landing (`LandingPage/*`) | Planos, FAQ, depoimentos, números | Planos vêm do banco; resto é texto fixo | incompleto (promessas sem entrega) | ver "Promessa x entrega" |

### Administração do cliente (`/admin/*`)

| Tela | Modal / ação | O que faz | Situação | Achado |
|---|---|---|---|---|
| Usuários › aba Usuários | Adicionar usuário | Edge `admin-invite-user` (convite por e-mail, perfil, cargo, fazendas) | ok; em Visão Global não faz nada | ADM-10, ADM-05 |
| Usuários › aba Usuários | Editar usuário | `UPDATE profiles` + RPC `admin_set_user_ban` | ok; "fazendas permitidas" não tem efeito | ADM-01 |
| Usuários › aba Usuários | Remover usuário | Edge `admin-remove-user` (perfil + login), com confirmação | ok | — |
| Usuários › aba Usuários | Histórico do usuário | Últimos 20 `audit_logs` por e-mail | ok | — |
| Usuários › aba Perfis | Novo/editar perfil (`ProfileForm`) | Matriz módulo × ação, 11 modelos por função, telas da Bovinocultura | ok; "Administração" é bloco único | ADM-11 |
| Usuários › aba Perfis | Excluir perfil | `DELETE perfis_usuario`, trata perfil em uso | ok | — |
| Usuários › aba Segurança | 10 chaves (senha, inatividade, sessão única, manutenção…) | Grava em `tenant_security_settings`; nada é aplicado no app do cliente | decorativo | ADM-03 |
| Aprovações | Nova/editar regra (`RuleFormModal`) | Grava módulo, faixa, níveis, aprovadores e SLA | incompleto (aprovadores e SLA não são usados) | ADM-02 |
| Aprovações | Aprovar / Rejeitar / Reverter | `UPDATE approval_queue`; rejeição pede motivo | com defeito (mesma pessoa aprova todos os níveis; exige `admin_config`) | ADM-02 |
| Aprovações | Cartões do topo | Contagens reais com gráfico inventado | decorativo (gráfico) | ADM-14 |
| Empresas & Fazendas | Nova/editar empresa, nova/editar fazenda | `unidades` / `fazendas`; limite de fazendas por gatilho | ok | — |
| Empresas & Fazendas | Excluir empresa/fazenda | `DELETE` sem ler o erro | com defeito | ADM-09 |
| Empresas & Fazendas | Histórico do item | Lista **todos** os logs do tenant, sem limite | com defeito | ADM-08 |
| Configurações › Sistema | Tema, métricas, metas, trava de carência | `tenants.settings` + `localStorage` | ok | — |
| Configurações › Sistema | Chave "Logs de auditoria" | Grava em `tenants.settings`; menu lê `profiles.settings`; gatilhos seguem gravando | decorativo | ADM-08 |
| Configurações › Bovinocultura | Salvar parâmetros | `fazendas.configuracoes` (mescla) | ok | — |
| Configurações › Períodos contábeis | Fechar / Reabrir mês, data de bloqueio | `periodos_contabeis`; gatilho no servidor | incompleto (trava por vencimento, sem motivo, erro cru) | ADM-06 |
| Configurações › Fechamento do rebanho | Fechar / Reabrir (com motivo) | RPCs `rebanho_fechar_periodo` / `rebanho_reabrir_periodo` | ok | — |
| Configurações › Certificado | Enviar .pfx, excluir | RPC `upsert_certificado_digital` (senha cifrada) | com defeito (validade inventada) | ADM-07 |
| Configurações › Categorias | CRUD de categorias, padrão | `categorias_sistema` | ok | — |
| Configuração fiscal | Salvar | `tenant_config_fiscal`, respeita `admin_config:write` | ok | — |
| Assinatura › Plano | MUDAR PARA {plano} | Edge `saas-change-plan`, sem confirmação | com defeito | SAAS-01, SAAS-09 |
| Assinatura › Módulos extras | Adicionar | Botão sem `onClick` | decorativo | SAAS-08 |
| Assinatura › Faturas | Pagar Agora | Chama `saas-create-checkout` sem `plan_id` (400) | com defeito | SAAS-07 |
| Assinatura › Faturas | Recibo (`InvoiceReceiptModal`) | Compara status em inglês; sempre "pendente" | com defeito | SAAS-18 |
| Assinatura | Cartão do plano | "ATIVA EM DIA", "Licença Vitalícia Administrativa" fixos | decorativo | SAAS-22 |
| Assinatura | `EmbeddedCheckoutModal` (Pix, cartão, boleto) | Cartão Stripe simula sucesso; chaves de teste fixas | decorativo / com defeito | SAAS-04 |
| Assinatura | Cancelar assinatura / exportar dados | Não existe | incompleto | SAAS-10 |
| Auditoria | Lista, filtros, dossiê, exportar | `audit_logs` (38 tabelas com gatilho) | ok; atos administrativos fora | ADM-08 |
| Intelligence Hub (Admin) | Checklist de segurança, score | Lê `tenants.settings.security` (campo que ninguém grava) | decorativo | ADM-12 |
| Meu Perfil | Salvar, avatar, preferências, histórico de login | `setTimeout`; histórico inventado | decorativo (só a chave de análise de uso funciona) | ADM-04 |
| `/admin/sentry-test` | Disparar erros de teste | Exposto a qualquer usuário com "admin" | incompleto | ADM-14 |

### Painel do dono do SaaS (`/saas/*`)

| Tela | Modal / ação | O que faz | Situação | Achado |
|---|---|---|---|---|
| Acesso ao painel | `SuperAdminGuard` | Aceita papel `admin` (dono de qualquer cliente) | com defeito | SAAS-11 |
| Tenants | Novo/editar tenant (`TenantForm`) | `tenants` | ok | — |
| Tenants | Ativar / suspender | `UPDATE tenants.status` + RPC `admin_set_tenant_ban` (não existe) | incompleto | SAAS-06, SAAS-21 |
| Tenants | Entrar como (impersonar) | `localStorage` + insert em `saas_audit_logs` (negado por RLS) | com defeito | SAAS-12 |
| Tenants | `CreateDemoModal` | Cria tenant demo e clona modelo; opções sem efeito | incompleto | SAAS-21 |
| Tenants | `DeleteDemoModal` | RPC `delete_demo_tenant` com confirmação digitada | ok | — |
| Planos | Novo/editar (`PlanForm`), excluir | `saas_plans` | ok; IDs do gateway vão para coluna que a cobrança não lê | SAAS-19 |
| Add-ons | CRUD | `saas_addons` | ok (venda ao cliente não existe) | SAAS-08 |
| Cobrança | Nova cobrança (`ChargeModal`) manual | `INSERT saas_invoices` | ok | — |
| Cobrança | Nova cobrança por gateway / Reenviar | `saas-create-checkout` sem `plan_id` (400) | com defeito | SAAS-07 |
| Cobrança | Marcar como paga | Atualiza a fatura; não reativa o tenant | incompleto | SAAS-06 |
| Cobrança | Bloquear | Fatura `bloqueado` + tenant `Suspenso`; diz "Tenant notificado" sem notificar | incompleto | SAAS-06, SAAS-23 |
| Cobrança | Reprocessar falhas | Só troca `atrasado` por `pendente` | decorativo | SAAS-20 |
| Gateway | Chaves e roteamento | Grava em tabela; funções leem variáveis de ambiente | decorativo (chaves) / ok (roteamento) | SAAS-19 |
| Gateway | Testar gateways | Lê a tabela e afirma "HTTP 200 OK" | decorativo | SAAS-19 |
| Campanhas | CRUD | `saas_campaigns`; desconto só na landing | incompleto | SAAS-17 |
| Leads | Lista, status, excluir | `saas_leads` | ok | — |
| Marca, Landing, Login, Broadcast | Salvar | `system_settings` | ok | — |
| Saúde | Quotas, latência, tentativas | Fórmulas sobre a quantidade de tenants | decorativo | SAAS-20 |
| Saúde / Visão geral | Reiniciar nó, limpar cache, flush Redis, rodar migrations | `select` em `saas_plans` + `setTimeout` | decorativo | SAAS-20 |
| Analytics | MRR, churn, LTV | Aproximações (preço de tabela, "suspenso" = churn) | incompleto | SAAS-20 |
| `SystemAuditDrawer` | Detalhe do log | IP, origem e payload fabricados | decorativo | SAAS-20 |
| `RetentionPolicyModal` | Dias de alerta / leitura / bloqueio | Estado local; "Salvar" grava chaves de gateway | decorativo | SAAS-20 |

## Achados — plataforma, planos, cobrança e onboarding

### SAAS-01 — Trocar de plano concede o plano antes do pagamento e a função quebra ao gravar a fatura
- Severidade: P0
- Tipo: SaaS
- Onde: `supabase/functions/saas-change-plan/index.ts:108-116` e `:300-318`; `supabase/functions/saas-create-checkout/index.ts:293` e `:296-314`; tabela `saas_invoices`; `src/pages/Admin/TenantBilling.tsx:123-153` e `:833-849`
- Hoje: a função cancela as faturas pendentes do cliente (`:108-113`), grava `tenants.plano = plan.name` (`:116`) e só depois tenta inserir a fatura com a coluna `payment_id` (`:309`). No banco real `saas_invoices` tem `id, tenant_id, plan_name, amount, status, due_date, paid_at, payment_link, created_at, gateway, boleto_url, notes, invoice_number, gateway_payment_ids, receipt_url, invoice_pdf` — não tem `payment_id`. O insert falha, a função devolve 500, mas o plano já foi trocado e as faturas antigas já foram canceladas. `saas-create-checkout` faz o mesmo (`:293`, `:305`).
- Para o cliente: um clique em "MUDAR PARA PLANO X" dá o plano mais caro sem pagar e apaga as cobranças em aberto. Para o dono do SaaS é perda direta de receita. O cliente honesto vê um erro técnico e não sabe se foi cobrado.
- Correção:
  1. Migration `20261218100000_assinatura_colunas.sql`: em `saas_invoices` adicionar `payment_id text`, `updated_at timestamptz default now()`, `target_plan_id uuid references saas_plans(id)`, `kind text not null default 'assinatura' check (kind in ('assinatura','troca_plano','addon','manual'))`; índice em `payment_id`. Em `tenants` adicionar `plano_pendente text`.
  2. `saas-change-plan`: remover o `update({ plano })` da linha 116 e o cancelamento de faturas das linhas 108-113. Gravar a fatura com `kind='troca_plano'`, `target_plan_id=plan.id` e `tenants.plano_pendente = plan.name`. Cancelar só faturas `kind='troca_plano'` anteriores ainda pendentes.
  3. Recusar plano com `is_public = false` ou `price <= 0` para quem não é SAAS_ADMIN (responder 400 "Plano indisponível").
  4. A troca efetiva (`tenants.plano = plano_pendente`, limpar `plano_pendente`) acontece só no webhook de pagamento confirmado (SAAS-02).
  5. `saas-create-checkout`: mesma regra; retirar `plano: plan.name` da linha 293.
  6. Envolver a criação da fatura e a chamada ao gateway de modo que falha no gateway não deixe fatura órfã: inserir a fatura primeiro como `pendente`, chamar o gateway, atualizar `gateway_payment_ids`; se o gateway falhar, marcar a fatura `cancelado` com `notes` do erro.
- Critério de aceite: com um tenant em trial, clicar em "MUDAR PARA" um plano pago: `tenants.plano` não muda, surge uma fatura `pendente` com `target_plan_id`. Simular o webhook pago: `tenants.plano` passa ao plano novo. Chamar a função com o id de um plano não público devolve 400.
- Esforço: M — Confiança: confirmada no código (repositório + esquema real; versão implantada não conferida)

### SAAS-02 — O webhook de pagamento não reconhece nenhum pagamento
- Severidade: P0
- Tipo: integração
- Onde: `supabase/functions/saas-webhook-receiver/index.ts:106-111`, `:118`, `:153-156`, `:167-182`, `:185-192`; tabelas `saas_invoices`, `tenants`, `saas_audit_logs`
- Hoje: a busca da fatura filtra por `payment_id` (`:109`), coluna que não existe: a consulta devolve erro e `invoice` fica nulo. O caminho de recorrência seleciona `tenants.valid_until` (`:118`), que também não existe (colunas reais: `id, type, document, nome, created_at, updated_at, status, settings, email, plano, is_template, is_demo, gateway_ids`). Resultado: "Tenant não localizado", HTTP 200. Além disso a atualização da fatura usa `updated_at` inexistente (`:155`) e não grava `paid_at`; o log usa colunas que `saas_audit_logs` não tem (as reais são `admin_id, action_type, target_tenant_id, details`). Não há tratamento de evento repetido nem de `payment_failed`, `subscription.deleted` ou estorno.
- Para o cliente: paga o Pix ou o boleto e continua como devedor. O dono do SaaS não sabe quem pagou.
- Correção:
  1. Depende das colunas de SAAS-01 e de `tenants.valid_until timestamptz` (mesma migration).
  2. Criar `saas_webhook_events (id uuid pk, gateway text, event_id text, received_at timestamptz default now(), payload jsonb, unique (gateway, event_id))`, RLS ligada sem policy (só service role). Inserir no início; se violar a unicidade, responder 200 sem reprocessar.
  3. Localizar a fatura por `payment_id` ou por qualquer valor de `gateway_payment_ids` (`stripe`, `asaas_pix`, `asaas_subscription`, `pagarme_subscription`, `pagarme_boleto`). No Stripe, comparar também `payload.data.object.subscription`.
  4. Ao confirmar: `status='pago'`, `paid_at=now()`, `updated_at=now()`; se `target_plan_id` não for nulo, aplicar o plano (`tenants.plano`, limpar `plano_pendente`); `valid_until = greatest(now(), valid_until) + 1 mês` (12 meses se `billing_cycle='annual'`); `status='ativo'`.
  5. Tratar `invoice.payment_failed` / `PAYMENT_OVERDUE` (fatura `atrasado`), `customer.subscription.deleted` / `SUBSCRIPTION_DELETED` (grava `settings.assinatura_cancelada_em`) e estorno (`PAYMENT_REFUNDED`, `charge.refunded` → fatura `estornado`).
  6. Gravar `saas_audit_logs` com as colunas reais: `action_type`, `target_tenant_id`, `details jsonb`.
  7. Checar o `error` de cada chamada ao banco e responder 500 quando falhar, para o gateway reenviar.
- Critério de aceite: enviar duas vezes o mesmo evento assinado de pagamento: a fatura fica `pago` com `paid_at`, `valid_until` avança uma única vez, há uma linha em `saas_webhook_events` e uma em `saas_audit_logs`.
- Esforço: M — Confiança: confirmada no código

### SAAS-03 — Segundo webhook sem validação de assinatura marca fatura como paga e reativa o tenant
- Severidade: P0
- Tipo: segurança
- Onde: `supabase/functions/saas-payment-webhook/index.ts:12-13`, `:33-37`, `:45-54`; `supabase/config.toml` (a função não está listada)
- Hoje: a função aceita qualquer corpo com `event: 'PAYMENT_RECEIVED'` ou `type: 'invoice.paid'`, procura a primeira fatura cujo `boleto_url` contenha o identificador recebido (`ilike '%…%'`), marca como `pago` e põe o tenant como `Ativo`, com a chave de serviço. O próprio código diz "In production, verify signatures here". A função `saas-webhook-receiver` já valida assinatura; esta é uma sobra.
- Para o cliente: qualquer pessoa com a chave pública do projeto (está no JavaScript do site) ou com um login de teste grátis consegue quitar uma fatura e sair de um bloqueio, enviando um identificador genérico como `http`.
- Correção: apagar a pasta `supabase/functions/saas-payment-webhook` e remover a função do projeto (`supabase functions delete saas-payment-webhook`, ação do dono). Conferir nos painéis do Asaas, Stripe e Pagar.me se algum webhook aponta para ela e reapontar para `saas-webhook-receiver`.
- Critério de aceite: `POST` em `/functions/v1/saas-payment-webhook` devolve 404. Nenhum gateway aponta para essa URL.
- Esforço: P — Confiança: confirmada no código (se a função está implantada, não conferi)

### SAAS-04 — Checkout de cartão é simulado e trafega o número do cartão pelo servidor
- Severidade: P0
- Tipo: integração
- Onde: `src/pages/Admin/components/EmbeddedCheckoutModal.tsx:11`, `:19-30`, `:89`, `:119-139`; `supabase/functions/saas-process-payment/index.ts:43-67`, `:74-80`, `:100-103`; `src/lib/stripe.ts:46`; `src/lib/pagarme.ts:33`
- Hoje: o formulário do Stripe é montado com `loadStripe('pk_test_mock123')` e o envio faz `setTimeout` e chama `onSuccess` ("Simula sucesso"), sem `confirmPayment`. No Pagar.me a chave pública é `'pk_test_XXXXXXXXXXXXXXXX'`. No Asaas o navegador envia número, validade e CVV para a Edge Function, que cria a cobrança em `https://sandbox.asaas.com` para o cliente fixo `cus_000005230912`, com CPF `00000000000`, e depois atualiza a fatura pela coluna inexistente `payment_id`. `src/lib/stripe.ts` e `src/lib/pagarme.ts` devolvem valores fixos e não são importados por ninguém.
- Para o cliente: digita o cartão, vê "Pagamento efetuado com sucesso!" e nada foi cobrado; ou o cartão é cobrado em nome de outro cadastro. Receber número de cartão no próprio servidor coloca o SaaS no escopo completo do PCI-DSS.
- Correção:
  1. Decidir um único caminho de cartão. Recomendado: Stripe com Payment Element, que já devolve `clientSecret` (`saas-create-checkout:152`).
  2. `EmbeddedCheckoutModal`: usar `loadStripe(transparentData.publicKey)` (a função já devolve `publicKey`); no envio chamar `stripe.confirmPayment({ elements, redirect: 'if_required' })`; só fechar com sucesso quando `paymentIntent.status === 'succeeded'`; mostrar o erro do Stripe traduzido.
  3. Remover do modal o formulário genérico de cartão (`handleGenericCardSubmit`) e apagar `supabase/functions/saas-process-payment`. Cartão por Pagar.me ou Asaas só com tokenização no navegador pelo SDK do gateway, em entrega separada.
  4. Apagar `src/lib/stripe.ts` e `src/lib/pagarme.ts`.
  5. O modal não declara pagamento concluído por conta própria: depois de `succeeded`, consultar a fatura até o webhook marcar `pago` (até 30 s) e então recarregar o tenant.
- Critério de aceite: em modo de teste do Stripe, o cartão `4242…` conclui, a fatura vira `pago` pelo webhook e o plano é aplicado; o cartão de recusa mostra mensagem em português e a fatura segue `pendente`. Nenhuma requisição do navegador leva número de cartão para `*.supabase.co`.
- Esforço: M — Confiança: confirmada no código

### SAAS-05 — O teste grátis nunca expira na tela, o servidor bloqueia em silêncio e a tela de bloqueio é um beco sem saída
- Severidade: P0
- Tipo: defeito
- Onde: `src/contexts/TenantContext.tsx:104-126`; `src/components/Guards/TrialExpirationGuard.tsx:5-18`; `src/pages/Upgrade/TrialExpiredScreen.tsx:11-14` e `:40-41`; `src/components/Layout/Layout.tsx:118-152`; função `fn_pode_modulo` (banco real); `src/App.tsx:444`
- Hoje: o cálculo começa com `if (!tenant || !tenant.created_at || !tenant.plan)`. A tabela `tenants` não tem coluna `plan` (é `plano`), então `isTrialExpired` é sempre `false` e `trialDaysLeft` sempre `null`: nem o muro nem o aviso "expira em N dias" aparecem. No servidor, `fn_pode_modulo` devolve `false` para qualquer ação que não seja leitura quando o plano contém "trial" e passaram 14 dias de `tenants.created_at`. Depois do 14º dia toda gravação falha com a mensagem do Postgres. Se o muro aparecesse, o botão iria para `/configuracoes/assinatura`, que não existe: a rota curinga redireciona para `/`, ainda dentro do guard. O texto cita "Porteira Aberta", "plano Confinamento" e "Elite ERP". Há ainda divergência de regra: a tela trata "porteira" como trial, o servidor exclui "porteira".
- Para o cliente: no 15º dia o sistema para de salvar sem dizer por quê. É o momento em que ele decidiria pagar e não encontra onde.
- Correção:
  1. Migration `20261218110000_trial_data_fim.sql`: `tenants.trial_ends_at timestamptz`; preencher com `created_at + interval '14 days'` onde `plano ilike '%trial%'`; `register_new_tenant` e `create_initial_tenant_and_farm` passam a gravar `trial_ends_at = now() + interval '14 days'`. Incluir a coluna em `tenants_protege_colunas`.
  2. `fn_pode_modulo`: trocar a conta por `t.trial_ends_at is not null and now() >= t.trial_ends_at and t.plano ilike '%trial%'`. Manter `admin_%` liberado.
  3. `TenantContext.tsx:104-126`: usar `tenant.plano` e `tenant.trial_ends_at`. `isTrial = plano` contém "trial"; `trialDaysLeft = ceil((trial_ends_at - agora) / 1 dia)`, mínimo 0; `isTrialExpired = agora >= trial_ends_at`. Remover o teste de "porteira".
  4. `TrialExpirationGuard`: com trial vencido, liberar `/admin/assinatura` e `/admin/perfil` (`useLocation`); nas demais rotas mostrar o muro.
  5. `TrialExpiredScreen`: `navigate('/admin/assinatura')`; nome do sistema vindo de `useSystemSettings().settings.system_name`; texto "Seu teste grátis de 14 dias terminou. Seus dados estão guardados: você continua podendo consultar tudo. Para voltar a lançar, escolha um plano."; segundo botão "Só consultar meus dados", que fecha o muro na sessão (o servidor já garante somente leitura).
  6. `Layout.tsx:118-152`: aviso a partir de 5 dias, com botão "Ver planos" para `/admin/assinatura`; trocar "acesso VIP (Porteira Aberta)" por "teste grátis".
  7. Teste em `TenantContext.test.tsx`: `{ plano: 'Plano Prenhez (Trial 14 Dias)', trial_ends_at: ontem }` → expirado; `{ … amanhã }` → 1 dia; plano pago → `null`.
- Critério de aceite: com `trial_ends_at` no passado, qualquer rota mostra o muro, "Ver planos" abre `/admin/assinatura` e a tela carrega; salvar um animal devolve mensagem legível (UX-08). Com 3 dias restantes o aviso aparece em todas as telas.
- Esforço: M — Confiança: confirmada no código

### SAAS-06 — Não existe motor de inadimplência: nada vence, nada bloqueia de verdade e nada reativa
- Severidade: P0
- Tipo: regra de negócio
- Onde: `supabase/migrations/20260620000000_billing_cron.sql` (função `process_billing_status`); `cron.job` (banco real); `src/components/Layout/Layout.tsx:37-53` e `:116-117`; `src/components/Billing/BillingBanner.tsx:29-35` e `:57-60`; `src/pages/Admin/SaaSAdminPanel/hooks/useSaaSAdminBilling.ts:118-190`; `useSaaSAdminTenants.ts:253-285`; `register_new_tenant` (banco real)
- Hoje:
  - No banco real não existe a função `process_billing_status` e `cron.job` só tem as três tarefas do CEPEA. Nenhuma fatura passa de `pendente` para `atrasado`, e nenhuma fatura mensal é gerada.
  - A migration antiga só agiria em tenants com `status = 'Ativo'`. O cadastro grava `'ativo'` (minúsculo), o webhook `'ativo'`, o painel `'Ativo'`/`'Suspenso'`, a demo `'Trial'`, o cron `'Bloqueio Parcial'`. Não há restrição de valores.
  - Na tela, `suspenso`/`bloqueado` mostra uma sobreposição com "REGULARIZAR AGORA" e "FALAR COM FINANCEIRO" sem `onClick`. O aviso amarelo depende de `tenant.plano_vencimento`, coluna que não existe.
  - No servidor, o status do tenant não é consultado: um cliente suspenso continua lendo e gravando pela API.
  - "Marcar como paga" não reativa o tenant. "Bloquear" diz "Tenant notificado" sem enviar nada. Suspender chama a RPC `admin_set_tenant_ban`, que não existe.
- Para o cliente: quem não paga usa para sempre; quem é suspenso por engano fica diante de um botão morto e precisa ligar.
- Correção:
  1. Migration `20261218120000_tenant_status_e_cobranca.sql`:
     - Normalizar: `update tenants set status = case lower(status) when 'ativo' then 'ativo' when 'trial' then 'ativo' when 'bloqueio parcial' then 'somente_leitura' when 'suspenso' then 'suspenso' when 'bloqueado' then 'suspenso' when 'cancelado' then 'cancelado' else 'ativo' end`; default `'ativo'`; `check (status in ('ativo','somente_leitura','suspenso','cancelado'))`.
     - Criar `saas_billing_policy` (linha única): `dias_aviso int default 3`, `dias_somente_leitura int default 7`, `dias_suspensao int default 15`; escrita só SAAS_ADMIN, leitura para autenticados.
     - Recriar `process_billing_status()` (SECURITY DEFINER, `search_path` fixo, `revoke` de `public`, `anon` e `authenticated`): (a) `pendente` com `due_date < current_date` → `atrasado`; (b) tenant `ativo` com fatura atrasada há `dias_somente_leitura` → `somente_leitura`; (c) há `dias_suspensao` → `suspenso`; (d) tenant sem fatura `atrasado` e com status `somente_leitura`/`suspenso` → `ativo`; (e) tenant pago com `valid_until` em até 5 dias e sem fatura `pendente` do próximo ciclo → gerar fatura `kind='assinatura'` no valor do plano mais add-ons, quando a recorrência não for do gateway.
     - `select cron.schedule('process_billing_status', '15 3 * * *', 'select public.process_billing_status()')`.
     - `fn_pode_modulo`: para ação diferente de `read` e módulo fora de `admin_%`, devolver `false` se `tenants.status in ('somente_leitura','suspenso','cancelado')`.
  2. Todo código passa a usar os quatro valores minúsculos: `useSaaSAdminTenants.ts:254`, `useSaaSAdminBilling.ts:166`, `useSaaSAdminState.tsx:553`, `:606`, `:652`, `TenantForm.tsx:93` e `:322`, `SaaSFilterModal.tsx:248`, webhook.
  3. `Layout.tsx:37-53`: `isLocked = status === 'suspenso'`, exceto em `/admin/assinatura` e `/admin/perfil`; `isReadOnly = status === 'somente_leitura'` → faixa "Sua assinatura está com N dias de atraso. O sistema está em modo consulta."; dias calculados pela fatura atrasada mais antiga (já consultada em `useSidebarAlerts.ts:75`). Remover `plano_vencimento`.
  4. `BillingBanner`: "REGULARIZAR AGORA" e "PAGAR AGORA" → `navigate('/admin/assinatura?tab=invoices')`; "FALAR COM FINANCEIRO" → `mailto:` de `system_settings.landing_contact_email` ou `https://wa.me/` de `landing_whatsapp`.
  5. `handleMarkPaid`: depois de pagar, se o tenant não tem outra fatura `atrasado`, `status='ativo'`. Remover a chamada a `admin_set_tenant_ban` e trocar o texto do aviso por "Serviço suspenso." enquanto não houver envio real (SAAS-23).
- Critério de aceite: fatura com `due_date` 8 dias atrás; rodar `select process_billing_status()` → fatura `atrasado`, tenant `somente_leitura`, salvar um lançamento é recusado com mensagem clara e a faixa aparece. Com 16 dias → `suspenso`, sobreposição com botão que abre a tela de faturas. Marcar a fatura como paga → `ativo` na hora.
- Esforço: G — Confiança: confirmada no código

### SAAS-07 — "Pagar agora" da fatura e cobrança por gateway não funcionam
- Severidade: P1
- Tipo: defeito
- Onde: `src/pages/Admin/TenantBilling.tsx:92-121`; `src/pages/Admin/SaaSAdminPanel/hooks/useSaaSAdminBilling.ts:86-97` e `:245-260`; `supabase/functions/saas-create-checkout/index.ts:75-82`
- Hoje: as três chamadas enviam `{ tenant_id, plan_name, amount, due_date, gateway }`. A função exige `tenant_id` e `plan_id` e responde 400. No cliente o código cai em "Link não disponível". No painel, cobrança por gateway dá "Erro ao comunicar com o Gateway". Se funcionasse, criaria nova assinatura no gateway e nova fatura a cada clique.
- Para o cliente: fatura pendente na tela sem meio de pagamento.
- Correção: criar a Edge Function `saas-pay-invoice` (corpo `{ invoice_id }`): valida com `exigirAdminDoTenant` usando o tenant da fatura; se a fatura já tem `gateway_payment_ids.asaas_pix`, busca de novo o QR Code desse pagamento; se tem `stripe`, recupera o `client_secret` do PaymentIntent; se tem boleto, devolve `boleto_url`; se não tem nada (fatura manual), cria cobrança avulsa pelo roteamento e grava os identificadores **na mesma fatura**. Devolve `transparent_data`. Trocar as três chamadas para `saas-pay-invoice`. Em `handlePayInvoice`, tratar `error` e mostrar a mensagem devolvida.
- Critério de aceite: fatura `pendente` → "Pagar Agora" abre o modal com Pix copia-e-cola e não cria outra linha em `saas_invoices`; clicar duas vezes mostra o mesmo QR Code.
- Esforço: M — Confiança: confirmada no código

### SAAS-08 — Add-ons não podem ser comprados nem cancelados pelo cliente
- Severidade: P1
- Tipo: lacuna funcional
- Onde: `src/pages/Admin/TenantBilling.tsx:1170-1188` (botão sem `onClick`); policies de `saas_tenant_addons` (insert, update e delete só SAAS_ADMIN); `src/contexts/TenantContext.tsx:286-352`; `fn_addon_total` (banco real)
- Hoje: a aba "Módulos Extras" lista os add-ons e mostra "Adicionar", sem ação. O servidor já soma add-ons ativos nos limites e a tela já soma módulos, mas a ativação só existe por SQL.
- Para o cliente: bate no limite de animais, lê "Contrate um add-on" na mensagem do gatilho e não tem como contratar.
- Correção:
  1. Edge Function `saas-addon-subscribe` (`{ addon_id, action: 'add' | 'cancel' }`), protegida por `exigirAdminDoTenant`. `add`: valida `is_active` e `metadata.eligible_plans`; cria fatura `kind='addon'` com valor proporcional aos dias até `tenants.valid_until` (`price * dias_restantes / 30`, 2 casas, mínimo R$ 1,00); insere `saas_tenant_addons` com `status='pending'`. O webhook (SAAS-02), ao pagar fatura `kind='addon'`, muda para `active`. `cancel`: grava `status='canceled'` e `current_period_end = valid_until`; o add-on vale até essa data.
  2. `process_billing_status` (SAAS-06): desativar add-ons `canceled` com `current_period_end < now()`; somar add-ons `active` na fatura do ciclo.
  3. `TenantBilling.tsx`: `onClick` em "Adicionar" com confirmação mostrando valor proporcional e valor mensal; para add-on ativo, "Cancelar" com confirmação e a data até quando vale.
  4. Ao perder add-on de animais ou usuários com uso acima do limite, não apagar nada: os gatilhos de limite já impedem novos cadastros.
- Critério de aceite: contratar "+500 animais" a 10 dias do vencimento gera fatura de um terço do preço; após o webhook, `fn_addon_total(tenant,'animals')` devolve 500 e o cadastro do animal passa.
- Esforço: M — Confiança: confirmada no código

### SAAS-09 — Upgrade e downgrade sem regra: sem confirmação, sem pro rata e sem checar o uso
- Severidade: P1
- Tipo: regra de negócio
- Onde: `src/pages/Admin/TenantBilling.tsx:833-849`; `supabase/functions/saas-change-plan/index.ts:89-106`, `:145-166`, `:199-210`
- Hoje: o botão chama a função direto, sem confirmação. A função cobra `plan.price + add-ons` cheio em qualquer data; só o Stripe recebe `proration_behavior`. No Asaas apenas altera o valor da assinatura. Não compara o uso atual (animais, usuários, fazendas) com os limites do plano novo, nem distingue upgrade de downgrade.
- Para o cliente: paga o mês duas vezes ao subir de plano no meio do ciclo; ao descer para um plano de 500 animais tendo 2.000, fica sem cadastrar e sem aviso.
- Correção:
  1. Regra única na função:
     - Upgrade (preço novo maior): vale após o pagamento da diferença proporcional, `(preço_novo − preço_atual) × dias_restantes / dias_do_ciclo`; o próximo ciclo cobra o preço novo. Se o tenant está em trial ou sem `valid_until`, cobra o preço cheio e inicia o ciclo.
     - Downgrade (preço novo menor): sem cobrança e sem crédito; grava `tenants.plano_pendente` e `settings.troca_plano_em = valid_until`; `process_billing_status` aplica na virada do ciclo.
     - Antes de aceitar downgrade, comparar `fn_animais_no_rebanho(tenant)`, contagem de `profiles` e de `fazendas` com `animals_limit`, `users_limit` e `farms_limit` do plano novo (0 = ilimitado). Se exceder, responder 409 com `{ excedentes: [{ recurso, uso, limite }] }`.
  2. Aceitar `dry_run: true`, que devolve `{ tipo, valor_agora, valor_proximo_ciclo, vigencia, excedentes }` sem gravar.
  3. `TenantBilling.tsx`: ao clicar, chamar com `dry_run` e abrir confirmação com esses valores. Em 409, listar o que reduzir ("Você tem 2.140 animais; o plano permite 500").
  4. Mostrar por plano os limites e, com `billing_cycle='annual'`, "/ano".
- Critério de aceite: upgrade no 15º dia de um ciclo de 30 gera fatura de metade da diferença; downgrade não gera fatura e a tela mostra "vale a partir de dd/mm"; downgrade com excesso de animais é recusado com a lista.
- Esforço: M — Confiança: confirmada no código

### SAAS-10 — Não há cancelamento, exportação completa dos dados nem encerramento da conta
- Severidade: P1
- Tipo: lacuna funcional
- Onde: `src/pages/Admin/TenantBilling.tsx` (inexistente); RPC `delete_demo_tenant` (só tenant demo); `tenants` tem 56 chaves estrangeiras `NO ACTION`; `src/pages/LandingPage/components/WorkflowSection.tsx:257-258`; `TrialExpiredScreen.tsx:54-55`
- Hoje: nenhuma tela cancela a assinatura. Não há "exportar tudo" (só exportações por tela). Não há exclusão de conta de cliente real.
- Para o cliente: é a pergunta do contador e do advogado antes de assinar. A landing e a tela de trial prometem as duas coisas, e a LGPD exige portabilidade e eliminação.
- Correção:
  1. Cancelar: Edge Function `saas-cancel-subscription` (`exigirAdminDoTenant`): cancela a assinatura no gateway (`DELETE /v1/subscriptions/{id}` no Stripe, `DELETE /api/v3/subscriptions/{id}` no Asaas, `DELETE /core/v5/subscriptions/{id}` no Pagar.me, tratando 404 como sucesso); grava `settings.assinatura_cancelada_em` e `settings.acesso_ate = valid_until`; cancela faturas `pendente` de ciclos futuros. `process_billing_status`: passado `acesso_ate`, `status='cancelado'`. Botão em `/admin/assinatura` com confirmação que diz até quando o acesso vale e que os dados ficam 90 dias.
  2. Exportar: Edge Function `tenant-export` (ADMIN do tenant) que gera um ZIP com um CSV por tabela do tenant, a partir de uma lista fixa de tabelas com `tenant_id` (excluir `certificados_digitais`, `push_subscriptions`, `user_drafts`, `record_locks`), salva em bucket privado `exports/{tenant_id}/` e devolve URL assinada de 24 h; registra em `audit_logs` (`action='EXPORT_TENANT'`). Botão "Exportar todos os meus dados", disponível mesmo com trial vencido ou tenant cancelado.
  3. Excluir: `tenants.exclusao_agendada_para timestamptz`. Botão "Encerrar conta e apagar dados", só com status `cancelado`, exige digitar o nome da empresa e agenda para 30 dias. Tarefa diária apaga os tenants vencidos reaproveitando a varredura de `delete_demo_tenant` em nova função `delete_tenant_definitivo(uuid)` (só service role) e remove os usuários em `auth.users`. Documentar em `/privacidade` o que a lei obriga a guardar.
- Critério de aceite: cancelar mantém o acesso até o fim do ciclo e depois vira consulta; o ZIP abre e traz `animais.csv` com a mesma contagem da tela; a exclusão agendada some após a data e o login deixa de existir.
- Esforço: G — Confiança: confirmada no código

### SAAS-11 — O painel do dono do SaaS abre para o administrador de qualquer cliente
- Severidade: P1
- Tipo: segurança
- Onde: `src/components/Guards/SuperAdminGuard.tsx:31-35` e `:39-43`; `register_new_tenant` (grava `role='ADMIN'`); policies `saas_audit_logs_isolation`, `Enable update for admins` em `saas_payment_settings` e `saas_plans_read_policy` (banco real)
- Hoje: o guard autoriza `admin`, `superadmin` ou `saas_admin`, e o dono de cada conta nasce `ADMIN`. Digitando `/saas` ele abre o painel da plataforma. O RLS limita os dados (só o próprio tenant, leads e chaves bloqueados), mas ele vê a tela inteira, todos os planos (inclusive não públicos, com IDs de gateway) e os indicadores inventados de infraestrutura. Em caso de erro de rede o guard cai num "fallback" pelo papel local. Além disso: (a) `saas_audit_logs_isolation` dá leitura de todas as linhas a qualquer perfil `ADMIN`; (b) `saas_payment_settings` aceita `UPDATE` de qualquer usuário cujo e-mail contenha `@tauze.com` (`LIKE '%@tauze.com%'`, casa com `fulano@tauze.com.qualquer.net`).
- Para o cliente: um comprador curioso encontra o "back-office" do fornecedor. Quando a trilha de impersonação funcionar (SAAS-12), vazaria entre clientes.
- Correção:
  1. `SuperAdminGuard.tsx`: usar `useSuperAdmin()` (aceita só `superadmin` e `saas_admin`); remover `admin` e o bloco de fallback (em erro, negar).
  2. Migration `20261218130000_saas_policies.sql`: `drop policy saas_audit_logs_isolation on saas_audit_logs`; `drop policy "Enable update for admins" on saas_payment_settings`; criar em `saas_audit_logs` policy de `INSERT` para `authenticated` com `with check (auth_helpers.is_saas_admin() and admin_id = auth.uid())`; `revoke all on saas_audit_logs from anon`; trocar `saas_plans_read_policy` por `using (is_public or auth_helpers.is_saas_admin() or name = (select plano from tenants where id = auth_helpers.get_auth_tenant()))`.
  3. Conferir que a landing (anônima) continua lendo os planos públicos.
- Critério de aceite: logado como ADMIN de um tenant comum, `/saas/tenants` redireciona para `/`; `select * from saas_audit_logs` devolve 0 linhas; `update saas_payment_settings` é negado para um e-mail `x@tauze.com.teste.net`.
- Esforço: P — Confiança: confirmada no código

### SAAS-12 — Acesso do suporte à conta do cliente sem trilha, sem aviso e sem saída
- Severidade: P1
- Tipo: segurança
- Onde: `src/pages/Admin/SaaSAdminPanel/hooks/useSaaSAdminState.tsx:1156-1168`; `src/contexts/TenantContext.tsx:158`, `:191-198`, `:449-461`; policies de `saas_audit_logs` (só `SELECT`); `supabase/functions/admin-invite-user/index.ts:60-68`
- Hoje: "Entrar como" grava `saas_impersonate_tenant_id` no `localStorage`, tenta inserir em `saas_audit_logs` e abre `/painel`. A tabela tem RLS ligada e nenhuma policy de `INSERT`: o registro é negado e o erro não é lido. Não há faixa avisando o suporte de que está na conta de um cliente, nem botão para sair (a chave fica no navegador indefinidamente), nem prazo, nem registro para o cliente. Como o super admin enxerga todos os tenants pelo RLS, o isolamento durante a impersonação depende só dos filtros `tenant_id` do front.
- Para o cliente: não sabe quando o fornecedor entrou na conta nem o que fez. Para o suporte, é fácil lançar na fazenda errada.
- Correção:
  1. Policy de `INSERT` de SAAS-11. Em `handleImpersonate`, ler o `error`; se falhar, não abrir a sessão e avisar.
  2. Exigir motivo (campo obrigatório, 10+ caracteres), gravado em `details.motivo`.
  3. Guardar `{ tenantId, startedAt }` e expirar em 60 minutos (`TenantContext` remove a chave e recarrega). Ao sair, inserir `action_type='IMPERSONATE_END'`.
  4. Componente `ImpersonationBar` no `Layout` (faixa fixa, cor de alerta): "Você está acessando {tenant.nome} como suporte — Sair", visível quando a chave existe e o papel é SAAS_ADMIN. "Sair" remove a chave e vai para `/saas/tenants`.
  5. Para o cliente: em `/admin/auditoria`, aba "Acessos do suporte", por RPC `listar_acessos_suporte()` (SECURITY DEFINER; devolve `created_at`, `action_type` e `details->>'motivo'` das linhas do próprio tenant; exige `fn_pode_modulo('admin_audit','read')`).
  6. Em `process_audit_log`, quando `auth_helpers.is_saas_admin()`, prefixar a descrição com "[suporte] ".
- Critério de aceite: impersonar exige motivo, cria linha em `saas_audit_logs`, mostra a faixa, expira em 60 min e aparece para o ADMIN do cliente em "Acessos do suporte".
- Esforço: M — Confiança: confirmada no código

### SAAS-13 — MFA por aplicativo é obrigatório para o dono da conta no primeiro acesso, sem alternativa e sem recuperação
- Severidade: P1
- Tipo: usabilidade
- Onde: `src/components/Guards/MFAGuard.tsx:19-29`; `src/App.tsx:382`; `src/pages/Auth/MFAEnroll.tsx:228`; policy restritiva `mfa_requirement_tenants` em `tenants` (banco real)
- Hoje: todo perfil `ADMIN` sem sessão `aal2` é levado para `/mfa-enroll`. O cadastro cria o dono como `ADMIN`, então a primeira tela depois de criar a conta é "Use Google Authenticator ou Authy". Não há pular, adiar, código por e-mail ou códigos de recuperação. Se o dono troca de celular, a saída é o suporte apagar o fator no painel do Supabase. A policy restritiva nega a própria linha de `tenants` ao ADMIN sem `aal2`.
- Para o cliente: o pecuarista pouco digital desiste antes de ver o sistema. Cada troca de aparelho vira chamado.
- Correção:
  1. MFA passa a ser escolha do cliente: a chave `tenant_security_settings.mfa_required` já existe (padrão `false`). `MFAGuard`: exigir `aal2` quando (a) papel `SAAS_ADMIN`, sempre; ou (b) o usuário tem fator verificado (`aal.nextLevel === 'aal2'`); ou (c) `mfa_required = true` e o papel é ADMIN. Nos demais casos, deixar passar.
  2. Policy `mfa_requirement_tenants`: mesma condição — só restringir quando `(auth.jwt()->>'aal') = 'aal1'` e existe fator verificado para o usuário, ou o tenant exige MFA. Criar `auth_helpers.usuario_tem_mfa()` (SECURITY DEFINER, lê `auth.mfa_factors`).
  3. Em Meu Perfil › Segurança (ADM-04): "Ativar verificação em duas etapas" e "Desativar" (pede um código válido antes de `mfa.unenroll`).
  4. Recuperação: o ADMIN do tenant pode "Redefinir MFA" de outro usuário em `/admin/usuarios`, via Edge Function `admin-reset-mfa` (`fn_pode_modulo('admin_users','write')`, mesmo tenant, service role apaga os fatores; registra em `audit_logs`). Para o próprio dono, o SAAS_ADMIN tem o mesmo botão no painel de tenants.
  5. No cadastro, mostrar depois do primeiro acesso um cartão dispensável "Proteja sua conta com verificação em duas etapas".
- Critério de aceite: conta nova entra direto no painel sem pedir MFA; ao ativar no perfil, o próximo login pede o código; com `mfa_required` ligado, ADMIN sem fator é levado ao cadastro do fator; "Redefinir MFA" destrava um usuário sem SQL.
- Esforço: M — Confiança: confirmada no código

### SAAS-14 — O cadastro não coleta os dados de cobrança e deixa pontas soltas
- Severidade: P1
- Tipo: regra de negócio
- Onde: `src/pages/Auth/TenantRegistration.tsx:171-253` e `:766-857`; `src/contexts/AuthContext.tsx:150-205`; `supabase/functions/saas-change-plan/index.ts:22-23` e `saas-create-checkout/index.ts:248`, `:268`; `register_new_tenant` (banco real)
- Hoje:
  - O formulário pede nome, nome da fazenda, e-mail e senha. A RPC aceita documento, telefone, cidade e estado, que a tela não envia, e não grava `tenants.document` nem `tenants.email`.
  - As funções de cobrança leem `tenant.documento` (a coluna é `document`) e usam `'00000000000'` e `contato@cliente.com` como reserva. O Asaas recusa CPF inválido, então o Pix não é gerado.
  - `signUp` e a RPC são duas chamadas: se a segunda falhar, fica um login sem empresa e a nova tentativa responde "e-mail já cadastrado".
  - Com confirmação de e-mail ligada no Supabase, não há sessão após o `signUp`; a tela diz "Conta criada com sucesso!" e manda para `/painel`, que cai no login sem explicar.
  - A política de senha é validada só no navegador.
  - Cadastro pelo Google não registra aceite dos termos.
- Para o cliente: cria a conta e, ao tentar pagar, o Pix não sai. O dono do SaaS não tem telefone para o contato do período de teste.
- Correção:
  1. Tela: campo "WhatsApp" (obrigatório, máscara, 10 ou 11 dígitos) e "Estado" (lista de UFs), enviados como `p_telefone` e `p_estado`. CPF/CNPJ fica para o momento do pagamento.
  2. `register_new_tenant`: gravar `tenants.email = p_email`, `tenants.document = v_clean_doc` quando informado, `status='ativo'` e `trial_ends_at` (SAAS-05).
  3. `saas-change-plan` e `saas-create-checkout`: ler `tenant.document`; sem documento válido (11 ou 14 dígitos), responder 422 `{ error: 'Informe o CPF ou CNPJ para emitir a cobrança.', campo: 'document' }`. Remover todos os valores de reserva (`00000000000`, `contato@cliente.com`, `c@c.com`).
  4. `/admin/assinatura`: bloco "Dados de cobrança" (CPF/CNPJ com dígito verificador por `src/utils/validators.ts`, razão social, e-mail financeiro, endereço), gravado por RPC `tenant_atualizar_dados_cobranca` (SECURITY DEFINER, `fn_pode_modulo('admin_billing','write')`), porque o gatilho `tenants_protege_colunas` protege parte da linha. Exigir antes do primeiro checkout.
  5. `AuthContext.registerTenant`: se `authData.session` for nulo, devolver `{ needsEmailConfirmation: true }` sem chamar a RPC; a tela mostra "Enviamos um link para {e-mail}. Abra-o para ativar a conta." Para esse caso e para o login órfão, `OnboardingGuard` já leva ao assistente (SAAS-15), que conclui a criação.
  6. Google: `OnboardingWizard` ganha a caixa de aceite dos termos e grava `terms_version` e `terms_accepted_at` em `auth.updateUser({ data })`.
- Critério de aceite: cadastro por e-mail grava telefone e UF; primeiro checkout sem CPF/CNPJ pede o documento e, com ele, gera o Pix; cadastro pelo Google não avança sem aceitar os termos; com confirmação de e-mail ligada, a tela informa que é preciso confirmar.
- Esforço: M — Confiança: confirmada no código (comportamento com confirmação de e-mail: suspeita, depende da configuração do Supabase)

### SAAS-15 — Não existe assistente de implantação: o primeiro dia começa num painel vazio
- Severidade: P1
- Tipo: lacuna funcional
- Onde: `src/pages/Onboarding/OnboardingWizard.tsx:76-108`; `src/components/Guards/OnboardingGuard.tsx:31-34`; `src/pages/Bovinocultura/components/OnboardingChecklist.tsx:71-107` (montado só em `LivestockDashboard.tsx:295`); `register_new_tenant` (cria "Fazenda Principal" com área 0); gatilho `clone_tenant_template_data`
- Hoje: quem se cadastra por e-mail já nasce com empresa e fazenda genérica, então nunca vê o assistente e cai em `/painel` vazio. O assistente de 3 passos (documento, razão social, fazenda) só aparece para quem entra pelo Google ou ficou sem empresa, e termina em `/dashboard`, rota inexistente. Existe uma lista de primeiros passos (fazenda, pastos, lotes, animais, pesagem, sanidade), mas só no painel da Bovinocultura; o primeiro item nasce marcado e aponta para `/admin/configuracoes`, enquanto a fazenda se edita em `/admin/config`. Não há passo para importar animais, saldo de estoque, contas bancárias com saldo inicial ou convite da equipe. Perfis prontos dependem de existir um tenant modelo (`is_template`). Não há dados de exemplo.
- Para o cliente: do cadastro ao primeiro lançamento útil são cerca de 9 telas que ele precisa descobrir sozinho (renomear fazenda → pasto → lote → animal ou planilha → pesagem). A landing promete "implantação em 7 dias com migração incluída".
- Correção:
  1. Componente `PrimeirosPassos` no topo de `ExecutiveDashboard` (rota `/painel`), visível para ADMIN até concluir ou dispensar (dispensa em `tenants.settings.primeiros_passos_dispensado`, não em `localStorage`). Passos, cada um com botão que abre a tela ou o modal certo e marca sozinho quando há dado:
     1. "Dê nome à sua fazenda" — feito quando `fazendas.nome <> 'Fazenda Principal'` e `area_total > 0`; abre `/admin/config` com o formulário da fazenda.
     2. "Cadastre os pastos" — `/bovinocultura/pasto`.
     3. "Crie os lotes" — `/bovinocultura/lote`.
     4. "Traga seu rebanho" — abre `AnimalImportModal` (já existe em `src/pages/Bovinocultura/components/AnimalImportModal.tsx`), com link "Baixar planilha modelo"; alternativa "cadastrar um a um".
     5. "Informe o saldo das contas" — `/financeiro/contas` (o formulário já tem saldo inicial).
     6. "Lance o estoque inicial" — `/estoque/insumo`.
     7. "Convide sua equipe" — `/admin/usuarios`.
     Substituir `OnboardingChecklist` por esse componente (mesma fonte de dados) e corrigir o link do passo 1.
  2. `OnboardingWizard.tsx:101`: redirecionar para `/painel`.
  3. Garantir os perfis prontos sem depender de tenant modelo: migration `20261218140000_perfis_padrao.sql` cria `fn_criar_perfis_padrao(p_tenant uuid)`, que insere, se o tenant não tiver nenhum perfil, Proprietário, Gerente da Fazenda, Capataz/Vaqueiro, Veterinário, Comprador, Financeiro e Contador (somente leitura), com as mesmas permissões de `applyTemplate` em `src/components/Forms/ProfileForm.tsx:169-224`; chamar em `register_new_tenant` e `create_initial_tenant_and_farm`; rodar para tenants existentes sem perfil.
  4. Dados de exemplo (opcional, P2): botão "Ver com dados de exemplo", que abre um tenant demo somente leitura.
- Critério de aceite: conta nova mostra "Primeiros passos" em `/painel` com 0 de 7; importar a planilha modelo marca o passo 4; o tenant novo já tem 7 perfis em Usuários › Perfis.
- Esforço: M — Confiança: confirmada no código

### SAAS-16 — Os módulos do plano só valem na tela; o servidor não confere
- Severidade: P2
- Tipo: SaaS
- Onde: `src/components/Guards/PermissionGuard.tsx:111-121`; `src/components/Sidebar/Sidebar.tsx:358-372`; `fn_pode_modulo` (não consulta `saas_plans.modules`)
- Hoje: o plano esconde menu e rota no navegador. As policies checam tenant e permissão do perfil, não o plano. Limites de animais, usuários e fazendas, esses sim, estão em gatilhos. A exceção `tenant.plano !== 'BETA_FREE'` é um nome mágico no front.
- Para o cliente: nenhum efeito direto. Para o dono do SaaS, um cliente técnico usa pela API módulos que não paga.
- Correção: em `fn_pode_modulo`, para ação diferente de `read`, mapear o módulo-pai para o nome do plano (`bovinocultura`→`Bovinocultura` ou `Pecuária`, `financeiro`→`Financeiro & Banco`, `compras`→`Compra & Cotação`, `comercial`/`vendas`→`Venda & CRM`, `logistica`/`estoque`→`Estoque`, `frota`→`Máquina & Frota`, `mercado`→`Mercado`) e devolver `false` se `saas_plans.modules` for um array que não contém o nome nem está em `metadata.module_id`/`combo_modules` de um add-on ativo. `modules` nulo = sem restrição. Trocar `BETA_FREE` por `saas_plans.settings.sem_restricao = true`. Ensaiar com os perfis do tenant QA antes de aplicar.
- Critério de aceite: tenant em plano sem "Máquina & Frota" recebe recusa ao inserir em `maquinas` pela API; em plano com o módulo, passa.
- Esforço: M — Confiança: confirmada no código

### SAAS-17 — A campanha de desconto aparece na landing e não é aplicada na cobrança
- Severidade: P1
- Tipo: regra de negócio
- Onde: `src/pages/LandingPage/components/PricingSection.tsx:94` e `:394-417`; `supabase/functions/saas-create-checkout/index.ts:108`; `saas-change-plan/index.ts:106`; tabela `saas_campaigns`
- Hoje: com campanha ativa, a landing mostra "N% OFF em todos os planos" e o preço com desconto. As funções de cobrança usam `plan.price + add-ons`, sem consultar campanha.
- Para o cliente: vê R$ 300 no anúncio e recebe cobrança de R$ 400. É propaganda enganosa pelo Código de Defesa do Consumidor.
- Correção: nas duas funções (e em `saas-pay-invoice`), buscar a campanha com `is_active`, `start_date <= now() <= end_date` e `target_plan_ids` vazio ou contendo o plano; aplicar `discount_percentage` só sobre o plano (não sobre add-ons). Adicionar a `saas_campaigns` a coluna `duracao_meses int default 1` e a `saas_invoices` as colunas `campaign_id uuid` e `discount_amount numeric`. Gravar em `tenants.settings.campanha = { id, ate }` para os ciclos seguintes. Mostrar "Desconto da campanha X: −R$ …" na confirmação da troca e no recibo. A landing deve dizer por quantos meses vale.
- Critério de aceite: com campanha de 20% ativa, o checkout de um plano de R$ 400 gera fatura de R$ 320 com `discount_amount = 80`; fora do período, R$ 400.
- Esforço: P — Confiança: confirmada no código

### SAAS-18 — O recibo da assinatura não serve como comprovante
- Severidade: P2
- Tipo: defeito
- Onde: `src/pages/Admin/components/InvoiceReceiptModal.tsx:28-30` e `:90`; `src/pages/Admin/TenantBilling.tsx:472-488`
- Hoje: o modal compara `invoice.status` com `'PAID'`, `'OVERDUE'` e `'PENDING'`; as faturas usam `pago`, `atrasado`, `pendente`. Toda fatura paga aparece como pendente. A data usa `invoice.updated_at` (coluna inexistente). Não há dados de quem emite nem de quem paga, nem número fiscal. O "Baixar PDF" depende de `receipt_url`/`invoice_pdf`, que ninguém preenche.
- Para o cliente: o contador pede o comprovante da despesa e ele não tem o que entregar.
- Correção: trocar as comparações para `pago`/`atrasado`/`pendente`; usar `paid_at`; incluir bloco "Prestador" (razão social, CNPJ e endereço em novos campos `system_settings.empresa_razao_social`, `empresa_cnpj`, `empresa_endereco`, editáveis na página de Marca) e "Tomador" (`tenants.nome`, `document`, e-mail); número `invoice_number` com 6 dígitos; botão "Imprimir / salvar PDF" (`window.print()` com folha de estilo de impressão). Deixar explícito "Recibo de pagamento — não substitui a nota fiscal de serviço". NFS-e automática é lacuna separada (P2): gravar `saas_invoices.nfse_numero` e `nfse_url` e permitir anexar manualmente no painel.
- Critério de aceite: fatura `pago` abre o recibo com "Pago em dd/mm/aaaa", CNPJ do prestador e CPF/CNPJ do cliente; imprimir gera uma página.
- Esforço: P — Confiança: confirmada no código

### SAAS-19 — As chaves de gateway da tela não são usadas e o "teste" finge sucesso
- Severidade: P2
- Tipo: integração
- Onde: `src/pages/Admin/SaaSAdminPanel/hooks/useSaaSAdminState.tsx:1080-1128` (salva `api_key`, `secret_key`, `encryption_key` em `saas_gateway_settings`) e `:914-972` ("HTTP 200 OK"); Edge Functions leem `Deno.env` (`saas-create-checkout:119-121`); `useSaaSAdminPlans.ts:76-78` grava `stripe_plan_id` e `pagarme_plan_id`, enquanto as funções leem `plan.settings.stripePlanId` e `plan.settings.pagarmePlanId` (`saas-create-checkout:135`, `:234`)
- Hoje: as chaves digitadas ficam em texto puro numa tabela e nenhuma função as lê. "Testar gateways" lê a tabela e afirma que todos responderam, sem chamar ninguém. O ID de plano do gateway vai para uma coluna e é lido de outra: a assinatura recorrente nunca é criada, sempre cai no pagamento avulso.
- Para o cliente: nada direto. Para o dono do SaaS: acredita ter configurado a cobrança e não configurou.
- Correção: (1) tirar os campos de chave secreta da tela e explicar "As chaves ficam nos segredos das Edge Functions"; manter ativo, ambiente e roteamento; migration zera `secret_key`, `api_key` e `encryption_key`. (2) Edge Function `saas-gateway-health` (só SAAS_ADMIN) que chama `GET /v1/balance` (Stripe), `GET /api/v3/myAccount` (Asaas) e `GET /core/v5/recipients?size=1` (Pagar.me) com as chaves do ambiente e devolve estado e mensagem por gateway; o botão passa a mostrar o resultado real. (3) Nas funções, ler `plan.stripe_plan_id`, `plan.pagarme_plan_id` e `plan.asaas_plan_id`.
- Critério de aceite: com a chave do Stripe ausente, o teste mostra "Stripe: chave não configurada"; plano com `stripe_plan_id` cria `subscription` no Stripe.
- Esforço: P — Confiança: confirmada no código

### SAAS-20 — Painel do dono do SaaS mostra infraestrutura e indicadores inventados
- Severidade: P2
- Tipo: SaaS
- Onde: `src/pages/Admin/SaaSAdminPanel/hooks/useSaaSAdminState.tsx:605-650` (carga do banco, cota S3, cota do banco, requisições e tentativas de invasão por fórmula sobre a quantidade de tenants; churn = % de suspensos), `:540-552` (MRR pelo preço de tabela de todo tenant não-trial), `:722-727` (política de retenção só em memória), `:756-1000` (reiniciar nó, limpar cache, flush Redis, rodar migrations: `select` em `saas_plans` + `setTimeout`); `src/pages/Admin/components/SystemAuditDrawer.tsx:36-79` (IP, origem e payload fabricados); `OverviewTab.tsx:81-129` (gráficos com números fixos); `useSaaSAdminBilling.ts:193-242` ("reprocessar" só troca o status); `useSaaSAdminTenants.ts:39-47` (colunas "usuários" e "storage" sempre 0); `SaaSAdminPanel.tsx:304-308` (o modal de retenção salva as chaves de gateway)
- Hoje: metade do painel é cenografia. O dono toma decisão de cobrança e de capacidade sobre números sem lastro.
- Para o cliente: indireto. Para a operação: risco de confiar em "Sistemas 100% saudáveis" e em MRR errado.
- Correção: (1) remover a aba Saúde e os botões de infraestrutura; no lugar, "Estado da plataforma" com dados reais: última execução de `process_billing_status` (`cron.job_run_details`), últimos eventos de `saas_webhook_events`, resultado de `saas-gateway-health`, contagem de faturas por status. (2) MRR = soma do valor da última fatura `pago` de cada tenant com `valid_until >= hoje`, normalizando anual/12. (3) Churn do mês = tenants com `assinatura_cancelada_em` no mês / pagantes no início do mês. (4) `SystemAuditDrawer`: mostrar só o que existe em `saas_audit_logs` (`action_type`, `details`, `created_at`, admin). (5) Coluna "usuários" por RPC `saas_tenants_uso()` (contagem de `profiles` e `fn_animais_no_rebanho` por tenant, só SAAS_ADMIN). (6) `RetentionPolicyModal` passa a editar `saas_billing_policy` (SAAS-06). (7) Remover "Reprocessar falhas" ou ligá-lo a `process_billing_status()`.
- Critério de aceite: nenhum número do painel muda ao alterar apenas a quantidade de tenants de teste; todo indicador tem consulta rastreável.
- Esforço: M — Confiança: confirmada no código

### SAAS-21 — Tenant de demonstração: opções sem efeito e sem usuário de demonstração
- Severidade: P2
- Tipo: lacuna funcional
- Onde: `src/pages/Admin/SaaSAdminPanel/hooks/useSaaSAdminTenants.ts:286-362`; `src/pages/Admin/components/CreateDemoModal.tsx:224-225`; `useSaaSAdminTenants.ts:253-285`
- Hoje: o modal oferece duração do trial, "injetar registros fictícios" e módulos. Os três vão para `tenants.settings` e ninguém os lê: a RPC `clone_tenant_from_template` é chamada sem eles. A demo nasce com plano "Porteira Aberta" e status "Trial", sem login próprio (só o super admin entra, por impersonação). Suspender um tenant chama a RPC `admin_set_tenant_ban`, que não existe (o erro é engolido).
- Para o cliente: o vendedor não consegue entregar ao interessado um acesso de demonstração com dados.
- Correção: (1) "Dados de exemplo" passa a chamar `seed_demo_tenant(p_tenant uuid)` (nova, só SAAS_ADMIN, recusa tenant com `is_demo = false`): 2 fazendas, 12 pastos, 6 lotes, 300 animais com 3 pesagens, 20 contas a pagar/receber, 15 insumos. (2) Campo "E-mail do interessado": convida como ADMIN da demo (reaproveitar `admin-invite-user`, com parâmetro `role` aceito só de SAAS_ADMIN). (3) `trial_ends_at = now() + trialDuration dias` (SAAS-05); plano "Demonstração" em `saas_plans` com `modules` = os escolhidos; status `ativo`. (4) Remover a chamada a `admin_set_tenant_ban`; suspender = `status='suspenso'` (SAAS-06).
- Critério de aceite: criar demo com dados e e-mail: o convidado define a senha, entra e vê 300 animais; no dia seguinte ao fim do prazo, a demo vira consulta.
- Esforço: M — Confiança: confirmada no código (conteúdo de `clone_tenant_from_template` não lido por inteiro)

### SAAS-22 — Tela "Assinatura & Planos" afirma coisas fixas e erradas
- Severidade: P2
- Tipo: usabilidade
- Onde: `src/pages/Admin/TenantBilling.tsx:695` ("ATIVA EM DIA"), `:701` ("Licença Vitalícia Administrativa"), `:561-566` ("3 Restringidos", "Diamond Precision"), `:226` (tempo limite de 3 s zera planos e faturas), `:268-269` (limite reserva de 15 usuários e 10 GB; lê `storage_limit`, a coluna é `storage_gb`), `:285-297` ("Vigência" = 30 dias quando não sabe)
- Hoje: todo cliente lê "ATIVA EM DIA" e "Licença Vitalícia Administrativa", inclusive o inadimplente e o trial. Em conexão lenta a tela aparece sem planos e sem faturas, sem aviso de erro.
- Para o cliente: informação de cobrança que não bate com a realidade gera desconfiança e chamado.
- Correção: selo calculado — trial: "Teste grátis — termina em dd/mm"; `ativo` com `valid_until`: "Em dia — renova em dd/mm"; fatura atrasada: "Pagamento em atraso há N dias"; `somente_leitura`/`suspenso`/`cancelado`: o próprio estado. Remover "Licença Vitalícia Administrativa", "Diamond Precision" e "3 Restringidos" (usar "N de M módulos"). Remover o `Promise.race` de 3 s e mostrar estado de erro com "Tentar de novo". Usar `storage_gb`. Mostrar animais usados/limite (`fn_animais_no_rebanho` por RPC) e fazendas usadas/limite ao lado de usuários.
- Critério de aceite: tenant em trial vê "Teste grátis — termina em …"; tenant com fatura atrasada vê o atraso; os limites exibidos são os do banco.
- Esforço: P — Confiança: confirmada no código

### SAAS-23 — Nenhuma comunicação de ciclo de vida é enviada
- Severidade: P2
- Tipo: lacuna funcional
- Onde: `supabase/functions` (não há função de e-mail); `useSaaSAdminBilling.ts:185` ("Tenant notificado")
- Hoje: os únicos e-mails são os do Supabase Auth (convite, redefinição). Não há boas-vindas, aviso de fim de teste, fatura emitida, falha de pagamento, suspensão, reativação, nem aviso ao aprovador ou ao usuário quando o limite do plano se aproxima. Push existe só para alertas de mercado.
- Para o cliente: descobre que o teste acabou quando o sistema para. O aprovador só vê a pendência se abrir o sistema.
- Correção: Edge Function `notify` com provedor transacional (Resend ou Amazon SES; segredo `EMAIL_API_KEY`) e modelos em português: `boas_vindas`, `trial_3_dias`, `trial_fim`, `fatura_emitida`, `fatura_atrasada`, `acesso_somente_leitura`, `acesso_suspenso`, `pagamento_confirmado`, `aprovacao_pendente`. Tabela `notificacoes_enviadas (tenant_id, tipo, ref_id, enviado_em, unique (tenant_id, tipo, ref_id))` para não repetir. `process_billing_status` enfileira por `pg_net`; o webhook envia `pagamento_confirmado`. WhatsApp fica para a segunda fase, usando o telefone de SAAS-14.
- Critério de aceite: tenant a 3 dias do fim do trial recebe um único e-mail; fatura que vira `atrasado` gera um e-mail com link para `/admin/assinatura?tab=invoices`.
- Esforço: M — Confiança: confirmada no código

### SAAS-24 — Nomes comerciais e de marca inconsistentes
- Severidade: P3
- Tipo: usabilidade
- Onde: `TrialExpiredScreen.tsx:40-41`, `:54`, `:62`; `Layout.tsx:144`; `register_new_tenant` ("Plano Prenhez (Trial 14 Dias)"); `useSaaSAdminTenants.ts:303` ("Porteira Aberta"); `TenantBilling.tsx:351` ("Plano Free (Licença Concedida)")
- Hoje: o mesmo teste grátis se chama "Plano Prenhez", "Porteira Aberta" e "passe VIP"; o sistema se chama "Tauze" e "Elite ERP"; a tela de trial vende o "plano Confinamento" mesmo que o cliente tenha escolhido outro.
- Para o cliente: parece produto inacabado.
- Correção: nome do sistema sempre de `system_settings.system_name`; o trial se chama "Teste grátis" em toda a interface; a tela de fim de trial oferece `tenants.settings.plano_preferido` quando existir, senão o plano com `settings.isRecommended`.
- Critério de aceite: busca por "Elite ERP", "Porteira Aberta" e "passe VIP" em `src/` não encontra texto de interface.
- Esforço: P — Confiança: confirmada no código

## Achados — administração do cliente

### ADM-01 — "Fazendas permitidas" do usuário não restringe nada
- Severidade: P1
- Tipo: segurança
- Onde: `src/components/Forms/UserForm.tsx:238-290`; `src/contexts/TenantContext.tsx:249-255` e `:402-410`; `src/hooks/useFarmFilter.ts:73-81`; policies (banco real: nenhuma menciona `fazendas_permitidas`; só `register_new_tenant` e `check_saas_admin_role` tocam na coluna)
- Hoje: o formulário de usuário grava a lista de fazendas. `TenantContext` carrega todas as fazendas do tenant (o comentário diz "gerenciada pelas RLS policies", mas `fazendas_select` filtra só por tenant). O seletor mostra todas e a "Visão Global" também. Nenhuma policy das tabelas operacionais considera a lista.
- Para o cliente: grupo com duas fazendas e um gerente por fazenda — cada gerente vê e altera o rebanho e o financeiro da outra.
- Correção:
  1. Migration `20261218150000_restricao_por_fazenda.sql`:
     - `auth_helpers.fazendas_do_usuario() returns uuid[]` (STABLE, SECURITY DEFINER): `null` (sem restrição) para SAAS_ADMIN, ADMIN e perfis cuja lista está vazia; caso contrário `profiles.fazendas_permitidas`.
     - `auth_helpers.pode_fazenda(p uuid) returns boolean`: `p is null or fazendas_do_usuario() is null or p = any(fazendas_do_usuario())`.
     - Policy **RESTRICTIVE** `restricao_fazenda` (`for all to authenticated using (auth_helpers.pode_fazenda(fazenda_id)) with check (auth_helpers.pode_fazenda(fazenda_id))`) nas tabelas com `fazenda_id`. Começar por: `animais, lotes, pastos, pesagens, sanidade, eventos_reprodutivos, confinamento, romaneios, contas_pagar, contas_receber, movimentacoes_estoque, maquinas, abastecimentos, manutencao_frota, pedidos_venda, notas_saida, solicitacoes_compra`. Em `fazendas`: `using (auth_helpers.pode_fazenda(id))` só para `SELECT`.
     - Ensaiar com um usuário real restrito (tenant QA). Atenção às RPCs SECURITY INVOKER que gravam em mais de uma fazenda e às linhas com `fazenda_id` nulo (ficam visíveis a todos).
  2. `TenantContext`: nenhuma mudança de consulta (o RLS filtra). Se `farms.length === 1`, forçar `isGlobalMode = false`.
  3. `Sidebar.tsx:659-669`: esconder "Visão Global" para quem tem lista não vazia e não é admin.
  4. `UserForm.tsx:285`: trocar o texto por "Sem nenhuma marcada, o usuário enxerga todas as fazendas."
- Critério de aceite: usuário com só a Fazenda A não vê a Fazenda B no seletor; `select` em `animais` da Fazenda B devolve 0 linhas; inserir animal na Fazenda B é recusado; ADMIN segue vendo tudo.
- Esforço: G — Confiança: confirmada no código

### ADM-02 — Alçada de aprovação é decidida no navegador e aprovada por quem não é aprovador
- Severidade: P1
- Tipo: regra de negócio
- Onde: `src/hooks/useApprovalQueue.ts:30-83`; chamadas em `src/pages/Finance/AccountsPayable/usePaymentMutation.ts:35`, `src/pages/Purchasing/PurchaseOrder.tsx:453`, `src/pages/Sales/Contracts.tsx:432`; `src/pages/Admin/ApprovalCenter.tsx:288-322`; policy `approval_queue_update` (exige `fn_pode_modulo('admin_config','write')`); `src/pages/Admin/components/RuleFormModal.tsx:224` e `:528`; `src/routes/AdminRoutes.tsx:181-192`
- Hoje:
  - Quem decide se um título, pedido ou contrato precisa de aprovação é o navegador: consulta as regras e insere na fila. Em erro, devolve `false` ("fail silently… fallback to auto-approval"). Conta a pagar criada por outro caminho (nota de entrada, compra de animais, ordem de serviço, API) nunca entra na fila.
  - Aprovar é um `UPDATE` que soma 1 em `current_stage`. A mesma pessoa clica três vezes e conclui os três níveis. Não há registro de quem aprovou cada etapa (`approved_by` é sobrescrito).
  - O servidor exige `admin_config:write`, não a ação `approve` do módulo nem o aprovador indicado na regra. O gerente financeiro com `financeiro:approve` não consegue aprovar; quem tem `admin_config` aprova tudo.
  - Aprovadores e SLA são gravados e não usados. O texto da regra promete "fluxo mandatório" e "só passará para a próxima etapa se a anterior aprovar no prazo do SLA".
  - A rota `/admin/aprovacoes` não tem guarda própria; quem não tem "admin" no perfil não acessa.
  - Já funciona no servidor: o solicitante não aprova o próprio item quando há mais de um usuário (`fn_aprovacao_sem_autoaprovacao`), título pendente ou rejeitado não é baixado (`fn_conta_pagar_exige_aprovacao`) e o pedido de compra muda de status com a decisão (`fn_aprovacao_atualiza_pedido`).
- Para o cliente: a alçada "acima de R$ 10 mil o dono aprova" é contornada lançando por outra tela. O controle que o dono acha que tem não existe.
- Correção:
  1. Migration `20261218160000_alcada_no_servidor.sql`:
     - `fn_alcada_regra(p_tenant uuid, p_modulo text, p_valor numeric) returns approval_rules`: regra ativa do módulo com `min_amount <= valor` e (`max_amount` nulo ou `>= valor`), maior `stages`.
     - Gatilho `AFTER INSERT` em `contas_pagar` (e `UPDATE OF valor` quando o valor sobe): havendo regra para `'financeiro'` e não havendo linha `pending`/`approved` na fila para o título, inserir em `approval_queue` (`reference_table='contas_pagar'`, `reference_id`, `amount`, `requester` = e-mail do JWT, `total_stages`, `rule_id`). Mesma coisa em `pedidos_compra` (`'compras'`). Adicionar `approval_queue.rule_id uuid`.
     - Tabela `approval_decisions (id, tenant_id, queue_id, stage int, decision text check (decision in ('approved','rejected','reverted')), decided_by uuid, decided_at timestamptz default now(), reason text)`, só `SELECT` por tenant.
     - RPC `aprovacao_decidir(p_queue_id uuid, p_decisao text, p_motivo text)` (SECURITY DEFINER): valida tenant; exige `fn_pode_modulo(<módulo do item>, 'approve')`; se a regra tem `approvers` com `profile` para o nível atual, exige que o usuário seja esse aprovador (id de usuário; se o cadastro guardar perfil, perfil igual); recusa se o usuário já decidiu um nível anterior do mesmo item (segregação) e se é o solicitante; grava em `approval_decisions`; avança `current_stage` ou conclui. Rejeição exige motivo de 3+ caracteres.
     - Trocar `approval_queue_update` para `using (auth_helpers.is_saas_admin())`: decisão só pela RPC.
  2. Front: `ApprovalCenter` chama a RPC; `useApprovalQueue.submitForApproval` deixa de inserir e apenas consulta se o item entrou na fila, para avisar "enviado para aprovação".
  3. Rota: `PermissionGuard` de `/admin/aprovacoes` passa a aceitar quem tem `approve` em qualquer módulo; item do menu no mesmo critério (hoje fica sob "Administração").
  4. SLA: mostrar na fila "vence em Xh" (`created_at + slaHours` do nível) e marcar atrasados. Sem escalonamento automático nesta entrega; ajustar o texto do formulário para "prazo esperado".
  5. Notificar o aprovador (SAAS-23, `aprovacao_pendente`).
- Critério de aceite: com regra "Financeiro ≥ 10.000, 2 níveis", um título de R$ 15.000 criado pela nota de entrada entra na fila sozinho; o lançador não aprova; o usuário A aprova o nível 1 e é recusado no nível 2; o usuário B conclui; `approval_decisions` tem 2 linhas; até lá a baixa é recusada.
- Esforço: G — Confiança: confirmada no código

### ADM-03 — A aba Segurança não aplica nenhuma política no app do cliente
- Severidade: P1
- Tipo: segurança
- Onde: `src/pages/Admin/UserManagement/hooks/useUserManagementState.tsx:564-594`; `src/hooks/useSecurityEnforcer.tsx` (usado só em `src/components/SaaSLayout/SaaSLayout.tsx:20`); `src/pages/Auth/DefinirSenha.tsx:40-49`; `src/pages/Auth/Login.tsx:170-172`; `supabase/functions/secure-login/index.ts` (não é chamado por nenhum arquivo de `src/`)
- Hoje: as 10 chaves são gravadas em `tenant_security_settings`. O único código que as lê roda apenas no painel do dono do SaaS. No ERP do cliente: senha forte não é exigida (só 8 caracteres), inatividade de 30 min não desloga, sessão única não vale, modo de manutenção não bloqueia, bloqueio por tentativas não existe (o login chama o Supabase direto), IP bloqueado e verificação geográfica não existem, `mfa_required` não é lido. A tela mostra "salvo" antes da resposta e ignora o erro.
- Para o cliente: liga "sessão expira em 30 min" pensando no computador do escritório e nada acontece.
- Correção:
  1. Chamar `useSecurityEnforcer()` em `src/components/Layout/Layout.tsx`. No hook, obter o papel de `useTenantProfile().userProfile.role` (hoje usa `user.role`, que vem de `user_metadata` e é `'user'` para todos; assim o modo de manutenção deslogaria o próprio administrador).
  2. Inatividade: mostrar aviso 60 s antes ("Você será desconectado por inatividade — Continuar").
  3. Senha: extrair `validarSenha(senha, politica)` para `src/utils/senha.ts` e usar em `DefinirSenha` e no cadastro. Como o convidado ainda não tem tenant carregado, ler a política por RPC `politica_senha_do_meu_tenant()` (SECURITY DEFINER; devolve só `min_8_chars`, `special_chars`, `num_letters`).
  4. Tentativas: `Login.tsx` passa a entrar pela Edge Function `secure-login` e chama `supabase.auth.setSession` com o retorno. Na função: contar por e-mail **e** por IP (`x-forwarded-for`), devolver mensagem genérica ("E-mail ou senha incorretos") e não o contador exato.
  5. `mfa_required`: ver SAAS-13.
  6. Remover da tela "Verificação Geo-IP" e "Forçar logout" (ou implementar "Encerrar todas as sessões" por função de serviço).
  7. `toggleSecuritySetting`: ler o `error`; em falha, reverter a chave e avisar.
- Critério de aceite: com "inatividade 30 min" ligada, sessão parada desloga com aviso prévio; com "caracteres especiais" ligada, o convidado não define `abcdefgh1`; a 5ª senha errada bloqueia por 10 min; o modo de manutenção bloqueia usuário comum e não o ADMIN.
- Esforço: M — Confiança: confirmada no código

### ADM-04 — "Meu Perfil" é simulado
- Severidade: P1
- Tipo: defeito
- Onde: `src/pages/Admin/ProfilePage.tsx:25-46`, `:60-65`, `:80-87`, `:89`
- Hoje: "Salvar" espera 800 ms e mostra sucesso sem gravar nome ou telefone. O histórico de login são três linhas fixas com o IP `189.12.34.56`, sob o título "Rastreabilidade completa das suas sessões". O botão da foto não faz nada. Tema, alertas e resumo diário não persistem. Não há troca de senha nem gestão de MFA. Só a chave de análise de uso funciona.
- Para o cliente: o usuário convidado não consegue trocar a própria senha dentro do sistema. O histórico falso é pior do que não ter histórico.
- Correção:
  1. Salvar: `supabase.from('profiles').update({ full_name, settings: { ...settings, telefone } }).eq('id', user.id)` e `refreshProfile()`; tratar erro.
  2. Senha: bloco "Trocar senha" (senha atual + nova + confirmação): reautenticar com `signInWithPassword` e chamar `auth.updateUser({ password })`, validando pela política (ADM-03).
  3. MFA: ativar e desativar (SAAS-13).
  4. Histórico: remover a lista inventada. Substituir por "Últimas ações" (`audit_logs` do próprio usuário, 20 linhas) e "Último acesso" (`auth.getUser().last_sign_in_at`).
  5. Foto: upload para o bucket `avatars/{user.id}` (policy: o dono escreve, o tenant lê) e gravar `profiles.avatar_url`; ou remover o botão.
  6. Preferências: remover "Alertas de BI" e "Resumo diário" até existirem (SAAS-23); ligar o tema ao `ThemeContext`.
- Critério de aceite: mudar o nome e recarregar mantém o nome; trocar a senha permite entrar com a nova; não aparece nenhum IP fixo.
- Esforço: M — Confiança: confirmada no código

### ADM-05 — Um e-mail só pode pertencer a uma organização; não há segundo administrador nem reenvio de convite
- Severidade: P1
- Tipo: regra de negócio
- Onde: `supabase/functions/admin-invite-user/index.ts:98-112` e `:116-128`; `profiles.tenant_id` (coluna única); `src/pages/Admin/UserManagement/hooks/useUserManagementState.tsx:625-634` e `:813-821`
- Hoje: convidar um e-mail que já tem login responde "Este e-mail já possui cadastro". O convite sempre grava `role='USER'`; a edição não altera papel; a tela impede remover administradores. O criador da conta é o único ADMIN e não há transferência de titularidade. Não há "Reenviar convite" nem indicação de convite pendente.
- Para o cliente: o veterinário e o contador terceirizados atendem várias fazendas com o mesmo e-mail, e a segunda fazenda não consegue convidá-los. Se o dono vende a fazenda ou troca de e-mail, só resolve por SQL.
- Correção:
  1. Curto prazo (P): em `admin-invite-user`, quando o e-mail já existe **sem tenant** (`profiles.tenant_id is null`), vincular e enviar link de acesso (`auth.admin.generateLink({ type: 'magiclink' })`) em vez de recusar. Quando existe em outro tenant, responder "Este e-mail já é usuário de outra fazenda. Peça para ele usar outro e-mail ou fale com o suporte."
  2. Papel: aceitar `role: 'ADMIN'` no convite e na edição quando quem chama é ADMIN (o gatilho `check_saas_admin_role` já permite). `UserForm` ganha "Tipo de acesso": "Administrador (acesso total)" ou "Por perfil". Remover a trava de `:813-821` e, no servidor (`admin-remove-user` e `admin_set_user_ban`), impedir remover ou inativar o **último** ADMIN ativo.
  3. Reenviar: botão "Reenviar convite" quando o usuário nunca entrou (acrescentar `ultimo_acesso` a `fn_usuario_auth_info`; pendente = `last_sign_in_at is null`), chamando `admin-invite-user` com `resend: true`.
  4. Médio prazo (G, decisão do dono): tabela `tenant_membros (user_id, tenant_id, role, perfil_id, cargo_id, fazendas_permitidas, ativo)`, seletor de organização no login e `auth_helpers.get_auth_tenant()` lendo a organização ativa. Toca todo o RLS; planejar à parte.
- Critério de aceite: convidar como Administrador cria usuário com acesso total; remover o último ADMIN é recusado com mensagem; "Reenviar convite" envia novo e-mail.
- Esforço: M (itens 1 a 3) / G (item 4) — Confiança: confirmada no código

### ADM-06 — Fechamento contábil trava pela data de vencimento, com erro cru e reabertura sem rastro
- Severidade: P1
- Tipo: regra de negócio
- Onde: função `check_periodo_aberto_fn` (banco real; gatilhos em `contas_pagar`, `contas_receber`, `movimentacoes_estoque`, `notas_fiscais`); `src/pages/Admin/PeriodManagementTab.tsx:187-213`; `periodos_contabeis` sem gatilho de auditoria
- Hoje: para contas a pagar e a receber, o gatilho olha `data_vencimento` do registro novo e lança `PERIOD_CLOSED` ou `AUTO_LOCKED`. Consequências: (a) título que vence em mês fechado não pode ser baixado depois (a baixa é um `UPDATE` com o mesmo vencimento); (b) mudar o vencimento de um título de mês fechado para mês aberto passa, porque o gatilho não olha o valor antigo; (c) pagamento com data em mês fechado passa se o vencimento está em mês aberto. Reabrir não pede motivo, e `periodos_contabeis` não tem auditoria. Não há conferência antes de fechar. O rebanho já tem fechamento com motivo e auditoria (`periodos_rebanho`).
- Para o cliente: fecha novembro, e em dezembro não consegue dar baixa num boleto de novembro pago com atraso; teria de reabrir o mês.
- Correção:
  1. Migration `20261218170000_periodo_contabil_regra.sql`, reescrevendo `check_periodo_aberto_fn` para `contas_pagar` e `contas_receber`:
     - `INSERT`: data de referência = `coalesce(data_competencia, data_emissao, data_vencimento)` (conferir as colunas existentes em `information_schema` e usar as que houver).
     - `UPDATE`: se só mudaram campos de baixa (`status`, `data_pagamento`/`data_recebimento`, `valor_pago`, conta bancária, juros, multa, desconto), validar o período da **data do pagamento**; se mudaram valor, vencimento, categoria ou parceiro, validar o período do registro **antigo** e do **novo**.
     - `DELETE`: validar o período do registro antigo.
     - Mensagens: `raise exception 'O mês %/% está fechado. Reabra o período em Administração > Configurações para alterar este lançamento.'` com `errcode = 'P0001'` e `hint = 'PERIODO_FECHADO'`.
  2. `periodos_contabeis`: colunas `reaberto_em`, `reaberto_por`, `motivo_reabertura`; gatilho `tr_audit_elite` (`process_audit_log`); RPCs `periodo_contabil_fechar(p_fazenda, p_ano, p_mes)` e `periodo_contabil_reabrir(p_id, p_motivo)` (motivo com 10+ caracteres), no molde das do rebanho. A tela passa a usá-las e pede o motivo.
  3. Antes de fechar, mostrar resumo: títulos em aberto com vencimento no mês, movimentos bancários não conciliados e notas de entrada sem título. Não impede; informa.
  4. Front: `src/utils/erros.ts` (UX-08) traduz `PERIODO_FECHADO`.
- Critério de aceite: com novembro fechado, baixar em 05/12 um título vencido em 20/11 passa; alterar o valor desse título é recusado com a mensagem em português; reabrir exige motivo e aparece na auditoria.
- Esforço: M — Confiança: confirmada no código (nomes das colunas de competência e emissão a conferir)

### ADM-07 — Validade do certificado digital é inventada
- Severidade: P1
- Tipo: defeito
- Onde: `src/pages/Admin/CertificateSettingsTab.tsx:225-236`
- Hoje: ao enviar o `.pfx`, o código grava `data_vencimento = hoje + 1 ano` ("Validade mockada"). A senha não é testada contra o arquivo.
- Para o cliente: o sistema diz que o certificado vale até uma data errada; vence antes e a emissão para. Senha errada só aparece na hora de emitir.
- Correção: ler o `.pfx` no navegador com `node-forge` (import dinâmico): `forge.pkcs12.pkcs12FromAsn1(forge.asn1.fromDer(binario), senha)`. Se lançar erro, "Senha do certificado incorreta." e não enviar. Extrair `notAfter`, `notBefore` e CN/CNPJ; preencher titular e CNPJ e gravar `data_vencimento = notAfter`. Recusar certificado vencido. Mostrar aviso na lista e no menu 30 dias antes (acrescentar a consulta em `useSidebarAlerts`).
- Critério de aceite: `.pfx` de teste com validade conhecida grava exatamente essa data; senha errada é recusada antes de salvar.
- Esforço: P — Confiança: confirmada no código

### ADM-08 — A auditoria não cobre os atos administrativos e aceita linha forjada
- Severidade: P2
- Tipo: segurança
- Onde: gatilhos `tr_audit_elite` (38 tabelas; sem `profiles`, `perfis_usuario`, `fazendas`, `unidades`, `approval_rules`, `approval_queue`, `periodos_contabeis`, `tenant_security_settings`, `certificados_digitais`, `contas_bancarias`, `cargos`, `categorias_sistema`); policy `audit_logs_insert`; `src/pages/Admin/SystemSettingsTab.tsx:594-625`; `src/components/Sidebar/Sidebar.tsx:336-343`; `src/pages/Admin/CompanyManagement.tsx:593-630`
- Hoje: mudanças de perfil de acesso, de papel de usuário, de fazenda, de regra de aprovação e de política de segurança não deixam rastro. Qualquer usuário do tenant pode inserir uma linha em `audit_logs` com `user_id` nulo e o texto que quiser. A chave "Logs de auditoria" grava em `tenants.settings.security` e o menu lê `profiles.settings.security`; os gatilhos gravam sempre. O "Histórico" de uma empresa ou fazenda lista todos os logs do tenant, sem filtro nem limite. `UPDATE` e `DELETE` de `audit_logs` já são só do SAAS_ADMIN.
- Para o cliente: "quem deu acesso ao financeiro para o fulano?" não tem resposta.
- Correção: (1) migration `20261218180000_auditoria_admin.sql`: criar `tr_audit_elite` nas 12 tabelas acima; para `certificados_digitais`, usar variante que remove `pfx` e senha do JSON; para `profiles`, remover `settings`. (2) Trocar `audit_logs_insert` para `with check (auth_helpers.is_saas_admin())`; o `logAudit` do front passa a chamar a RPC `registrar_auditoria(p_action, p_entity, p_entity_id, p_description)`, que carimba `user_id = auth.uid()`, o e-mail do JWT e o tenant. (3) Remover a chave "Logs de auditoria" e a leitura em `Sidebar.tsx:336-343`. (4) `handleViewLogs`: filtrar por `record_id = item.id`, com `limit(50)`. (5) Nem o SAAS_ADMIN deveria apagar: revogar `DELETE` e deixar a limpeza para tarefa de retenção.
- Critério de aceite: alterar as permissões de um perfil gera linha com antes e depois; `insert` direto em `audit_logs` por usuário comum é negado; o histórico de uma fazenda mostra só as linhas dela.
- Esforço: M — Confiança: confirmada no código

### ADM-09 — Excluir empresa ou fazenda engole o erro e pode apagar contas bancárias e depósitos em cascata
- Severidade: P2
- Tipo: defeito
- Onde: `src/pages/Admin/CompanyManagement.tsx:558-591`; chaves estrangeiras para `fazendas` (banco real: 45 `NO ACTION`, 7 `CASCADE` — `certificados_digitais`, `contas_bancarias`, `depositos`, `lcdpr_terceiros`, `periodos_contabeis`, `periodos_rebanho`, `romaneios`)
- Hoje: o `delete` não lê o `error`. Se a fazenda tem animais, o banco recusa e a tela não diz nada. Se não tem dependentes `NO ACTION`, a exclusão apaga em cascata contas bancárias, depósitos, certificados e períodos fechados. A confirmação é genérica.
- Para o cliente: clica em excluir e "não acontece nada"; ou perde a conta bancária cadastrada junto.
- Correção: RPC `fazenda_pode_excluir(p_id uuid)`, que devolve a contagem por tabela dependente (animais, lotes, pastos, contas a pagar/receber, movimentações, contas bancárias, depósitos…). Se houver qualquer dependente, a tela mostra "Esta fazenda tem 320 animais, 4 pastos e 2 contas bancárias. Transfira ou exclua esses registros antes." e não exclui. Sem dependentes, confirma digitando o nome e exclui lendo o `error`. Migration: trocar as 7 chaves `CASCADE` por `RESTRICT`, exceto `periodos_contabeis` e `periodos_rebanho`. Mesmo tratamento para `unidades`. Opcional: `fazendas.ativa boolean` para "desativar" em vez de excluir.
- Critério de aceite: excluir fazenda com animais mostra a lista do que impede; excluir fazenda vazia com conta bancária é recusado; fazenda realmente vazia é excluída com confirmação.
- Esforço: P — Confiança: confirmada no código

### ADM-10 — Em "Visão Global", salvar usuário ou perfil não faz nada
- Severidade: P2
- Tipo: defeito
- Onde: `src/pages/Admin/UserManagement/hooks/useUserManagementState.tsx:615-617` e `:695-697`
- Hoje: `handleAddUser` e `handleAddProfile` começam com `if (!activeFarm) return;`. Em Visão Global `activeFarm` é nulo: o botão "Salvar" não grava nem avisa.
- Para o cliente: preenche o convite, clica em salvar e nada acontece.
- Correção: usuários e perfis são do tenant, não da fazenda. Trocar as duas guardas por `if (!activeTenantId) { toast.error('Organização não carregada. Recarregue a página.'); return; }` e usar `activeTenantId` no lugar de `activeFarm.tenantId` (`:621`, `:703`).
- Critério de aceite: em Visão Global, criar um perfil e convidar um usuário funcionam.
- Esforço: P — Confiança: confirmada no código

### ADM-11 — A matriz de permissões trata "Administração" como um bloco e `approve` só vale em Compras
- Severidade: P2
- Tipo: regra de negócio
- Onde: `src/components/Forms/ProfileForm.tsx:30-45`; `src/routes/AdminRoutes.tsx:42`, `:52`, `:78`, `:148`, `:166`; gatilhos `trg_solicitacao_compra_exige_approve` e `trg_mapa_cotacao_exige_approve`; `fn_pode_modulo`
- Hoje: o servidor distingue `admin_users`, `admin_config`, `admin_billing` e `admin_audit`, mas o formulário só oferece "Administração do Sistema" (ler, gravar, excluir). Dar ao financeiro acesso à assinatura dá junto usuários, configurações e auditoria. A ação `approve` aparece para Financeiro, Comercial e Compras, mas só Compras tem gatilho. As demais telas da Administração (hub, aprovações, perfil) passam só pelo guard "admin".
- Para o cliente: não consegue montar o perfil "Financeiro que paga a assinatura e vê faturas, sem mexer em usuários".
- Correção: no `ProfileForm`, abrir "Administração" em quatro linhas (`admin_users` "Usuários e perfis", `admin_config` "Empresas, fazendas e configurações", `admin_billing` "Assinatura e faturas", `admin_audit` "Auditoria"), como já é feito com as telas da Bovinocultura (`:49-59`). Ajustar os modelos: Proprietário = os quatro com gravação; Financeiro = `admin_billing: ['read','write']`; Contador e Auditor = `admin_audit: ['read']`. No menu, cada subitem da Administração com a sua chave (`Sidebar.tsx:63-70`). `approve` do Financeiro e do Comercial passa a valer com ADM-02.
- Critério de aceite: perfil só com `admin_billing` vê apenas "Assinatura & Planos" no menu da Administração e `/admin/usuarios` mostra "sem permissão".
- Esforço: P — Confiança: confirmada no código

### ADM-12 — Intelligence Hub da Administração: checklist lê o campo errado e o "score" é inventado
- Severidade: P2
- Tipo: defeito
- Onde: `src/pages/Admin/AdminIntelligenceHub.tsx:100-134`; `src/hooks/report-handlers/governanca.ts:373-394`
- Hoje: o checklist de segurança lê `tenant.settings.security.{mfaEnabled, strongPasswords, …}`, campos que nenhuma tela grava (a aba Segurança grava em `tenant_security_settings`). Resultado: sempre "Recomendado" ou "Não configurado". O "Score de Governança" é `100 − 5 × exclusões nos últimos 20 logs`: excluir um registro por engano derruba a nota.
- Para o cliente: um painel que contradiz a aba de segurança ao lado.
- Correção: ler `tenant_security_settings` (mesma consulta de `useUserManagementState`) e a cobertura de MFA de `profiles_view.mfa_enabled`. Trocar o "score" por fatos: usuários ativos/limite, % de usuários com MFA, usuários sem acesso há 60 dias (`fn_usuario_auth_info` com `ultimo_acesso`), perfis com acesso total, pendências de aprovação, mês contábil mais recente fechado. Cada item com link para a tela onde se resolve.
- Critério de aceite: ligar "senha forte" na aba Segurança muda o item do hub; não existe mais número de "score".
- Esforço: P — Confiança: confirmada no código

### ADM-13 — LGPD: só o cadastro de parceiros está coberto
- Severidade: P2
- Tipo: lacuna funcional
- Onde: `supabase/migrations/20261213450000_lgpd_consentimento_exportacao_anonimizacao.sql`; `20261217100000_lgpd_retencao_sisbov_5_anos.sql` (`lgpd_processar_anonimizacoes_agendadas`); `cron.job` (sem tarefa de LGPD); `src/pages/Sales/components/LgpdTitularModal.tsx`; `src/pages/Legal/PoliticaPrivacidade.tsx:86-90`; `docs/conformidade-lgpd-lcdpr-sisbov.md` §7
- Hoje: existem consentimento, exportação e anonimização para **parceiros**, com respeito à guarda do SISBOV. Faltam: (a) a tarefa que processa as anonimizações agendadas (a função existe, não está no cron); (b) o titular **usuário do sistema** (exportar e eliminar os próprios dados); (c) exportação e eliminação do tenant (SAAS-10); (d) canal do titular (`VITE_PRIVACY_EMAIL` não definido: a página pública diz "canal ainda não configurado"); (e) IP e reaceite quando a versão dos termos muda, e aceite no Google (SAAS-14); (f) `audit_logs.old_data/new_data` guardam dados pessoais sem prazo.
- Para o cliente: empresa maior pede o contrato de tratamento de dados e a política; a página pública hoje se declara incompleta.
- Correção: (1) `select cron.schedule('lgpd-anonimizacoes', '30 3 * * *', 'select public.lgpd_processar_anonimizacoes_agendadas()')`, depois de confirmar que a função aceita execução sem sessão. (2) Definir `VITE_PRIVACY_EMAIL` no ambiente de produção e falhar a compilação de produção se estiver vazio. (3) Meu Perfil › "Meus dados": "Baixar meus dados" (JSON com `profiles` e as últimas 1.000 linhas de `audit_logs` do usuário) e "Excluir minha conta" (remove pelo caminho de `admin-remove-user`; bloqueia se for o último ADMIN). (4) Tabela `termos_aceites (user_id, versao, aceito_em, ip)` gravada por RPC que lê o IP do cabeçalho; ao entrar, se `versao <> TERMS_VERSION`, abrir modal de reaceite. (5) Retenção: função mensal que remove `old_data` e `new_data` de `audit_logs` com mais de 5 anos, mantendo ação, entidade, usuário e data.
- Critério de aceite: anonimização agendada para ontem é processada na madrugada; a página `/privacidade` mostra o e-mail do canal; usuário baixa os próprios dados em JSON.
- Esforço: M — Confiança: confirmada no código (item 1: comportamento sem sessão a conferir)

### ADM-14 — Acabamentos: gráficos inventados nas Aprovações e tela de teste do Sentry exposta
- Severidade: P3
- Tipo: usabilidade
- Onde: `src/pages/Admin/ApprovalCenter.tsx:424-469`; `src/routes/AdminRoutes.tsx:193-208`
- Hoje: os quatro cartões das Aprovações têm linha de tendência com números fixos (5, 3, 4, 2; 10.000, 15.000…). A rota `/admin/sentry-test` (dispara erros de propósito) está disponível para qualquer cliente com acesso à Administração.
- Para o cliente: gráfico que não significa nada; página interna de desenvolvimento acessível.
- Correção: remover a propriedade `sparkline` dos quatro cartões (ou calcular por dia dos últimos 30 dias a partir de `created_at`). Registrar a rota `sentry-test` só quando `import.meta.env.DEV`, ou envolvê-la em `SuperAdminGuard`.
- Critério de aceite: sem números fixos em `ApprovalCenter.tsx`; em produção `/admin/sentry-test` redireciona.
- Esforço: P — Confiança: confirmada no código

## Achados — transversais de produto

### UX-01 — Usuário não administrador em "Visão Global" quebra as listagens
- Severidade: P1
- Tipo: defeito
- Onde: `src/hooks/useFarmFilter.ts:37-44` e `:73-76`; `src/components/Sidebar/Sidebar.tsx:659-669`
- Hoje: `hasGlobalPermission` faz `permissions.includes('global_view')`, onde `permissions` é `perfis_usuario.permissoes`. No formato atual esse campo é um objeto (`{ bovinocultura: ['read'] }`), que não tem `includes`: para quem não é admin a expressão lança `TypeError`. Isso roda dentro de `applyFarmFilter` sempre que `isGlobalMode` é verdadeiro, e "Visão Global" é oferecida a todos. O modo fica salvo em `localStorage` (`tauze_global_mode`): o erro volta a cada acesso.
- Para o cliente: o vaqueiro toca em "Visão Global" e todas as listas param de carregar, inclusive depois de sair e entrar.
- Correção: reescrever `hasGlobalPermission` com `usePermissions`: `isAdminRole(role) || (Array.isArray(p) ? p.includes('global_view') || p.includes('all') : Array.isArray(p?.global_view) && p.global_view.includes('read'))`. Acrescentar ao `ProfileForm` a opção "Ver todas as fazendas juntas (Visão Global)", gravando `permissoes.global_view = ['read']`. Esconder "Visão Global" de quem não tem a permissão. Teste em `useFarmFilter.test.ts` com permissões em objeto e modo global.
- Critério de aceite: usuário com perfil em formato de objeto em Visão Global carrega a lista de animais sem erro no console.
- Esforço: P — Confiança: confirmada no código (falta ver ao vivo)

### UX-02 — Telas pagas somem do menu quando o plano tem lista de módulos
- Severidade: P1
- Tipo: defeito
- Onde: `src/components/Sidebar/Sidebar.tsx:356-386`; `src/config/saasModules.ts:102-112`; `src/utils/planModules.ts:22-27`; menu em `Sidebar.tsx:189-207`
- Hoje: cada subitem do menu só aparece se `"Módulo:Tela"` constar em `saas_plans.modules`. A lista usada para montar os planos (`SAAS_MODULES`) não tem "Financeiro & Banco:Fluxo de Caixa" nem "Financeiro & Banco:LCDPR", e a exceção `TELAS_QUE_ACOMPANHAM_O_MODULO` cobre só quatro telas. Em qualquer plano com lista, Fluxo de Caixa e LCDPR ficam fora do menu, embora a rota abra. Toda tela nova terá o mesmo destino.
- Para o cliente: paga o módulo Financeiro e não encontra o Fluxo de Caixa.
- Correção: inverter a regra. Subitem aparece se o módulo-pai está no plano **e** (o plano não lista nenhuma tela daquele módulo **ou** lista aquela tela **ou** a tela não existe em `SAAS_MODULES`). Implementar em `planoTemModulo(modulos, nome, { telasConhecidas })` e apagar `TELAS_QUE_ACOMPANHAM_O_MODULO`. Acrescentar a `SAAS_MODULES` as telas que faltam (Fluxo de Caixa, Adiantamentos, LCDPR, Configuração fiscal, Ofertas por praça). Criar teste que percorre `menuItems` e falha se algum subitem não constar em `SAAS_MODULES`.
- Critério de aceite: plano com `modules = ['Financeiro & Banco', 'Financeiro & Banco:Contas a Pagar']` mostra Contas a Pagar, Fluxo de Caixa e LCDPR, e esconde Contas a Receber.
- Esforço: P — Confiança: confirmada no código (depende de os planos em produção terem lista; não li `saas_plans`)

### UX-03 — "Funciona sem internet" vale para poucas operações
- Severidade: P1
- Tipo: lacuna funcional
- Onde: `src/lib/offlineJobHandlers.ts:355-361` (cinco tipos: pesagens, manejo sanitário, trato, evento reprodutivo, remanejamento); `src/lib/offlineCache.ts` (usado só em `src/components/Modals/BatchWeightModal.tsx:32`); `src/pages/Fleet/components/Checklist.tsx`; `src/pages/LandingPage/components/FAQSection.tsx:17-18`
- Hoje: a fila offline cobre cinco operações da Bovinocultura e o checklist diário da Frota. A lista de animais fica guardada no aparelho só para a pesagem em lote. As demais telas precisam de sinal para abrir as listas (animais, lotes, produtos), mesmo que o envio fosse para a fila. Abastecimento, que a landing cita, não entra na fila. A sessão expira sem sinal ("Sessão expirada: entre novamente para enviar", `offlineJobHandlers.ts:39`).
- Para o cliente: no curral sem sinal, a pesagem funciona; vacinação e abastecimento dependem de ter aberto a tela antes, com sinal.
- Correção: (1) definir o "modo campo" como produto: quatro tarefas garantidas sem sinal — pesagem em lote, vacinação/manejo sanitário, trato e abastecimento. (2) Para cada uma, guardar as listas necessárias com `cacheSet` ao abrir com sinal (animais do lote, produtos sanitários com saldo, máquinas, dietas) e ler com `cacheGet` quando a consulta falhar, mostrando "dados de dd/mm hh:mm". (3) Criar o tipo `abastecimento_insert` com chave de idempotência (coluna `client_uuid` única em `abastecimentos`). (4) Botão "Preparar para o campo" no menu móvel, que baixa as listas da fazenda ativa e mostra o que ficou disponível. (5) Ajustar a landing (ver "Promessa x entrega").
- Critério de aceite: com o aparelho em modo avião, depois de "Preparar para o campo", abrir e salvar pesagem, vacinação, trato e abastecimento; ao voltar o sinal, os quatro sobem uma única vez.
- Esforço: G — Confiança: suspeita (li os tipos da fila e o uso do cache; não testei tela a tela sem sinal)

### UX-04 — A "busca global" só navega pelo menu
- Severidade: P2
- Tipo: lacuna funcional
- Onde: `src/components/Navigation/CommandPalette.tsx` (1.245 linhas, nenhuma consulta ao banco; lista fixa de rotas a partir de `:57`); `src/components/Layout/Header.tsx:83-88`
- Hoje: a caixa de busca do cabeçalho abre uma paleta com atalhos de tela. Não busca animal por brinco, parceiro, lote, título ou nota. Não respeita perfil nem plano: mostra telas que o usuário não pode abrir.
- Para o cliente: digita o brinco do animal e nada vem.
- Correção: filtrar os itens com `usePermissions().can` e `planoTemModulo` (mesma função do menu). Acrescentar busca de dados com 3+ caracteres e espera de 300 ms: animais (`brinco`, `brinco_eletronico`, `nome`), parceiros (`nome`, `cnpj_cpf`), lotes (`nome`), contas a pagar/receber (`descricao`, número do documento), máquinas — 5 resultados por grupo, só nos módulos que o usuário lê, com `applyFarmFilter`; ao escolher, abrir o detalhe.
- Critério de aceite: digitar um brinco existente mostra o animal e abre a ficha; usuário sem Financeiro não vê telas nem títulos do Financeiro.
- Esforço: M — Confiança: confirmada no código

### UX-05 — Atalhos de teclado tomam Ctrl+P, Ctrl+F, Ctrl+N e Ctrl+T
- Severidade: P2
- Tipo: usabilidade
- Onde: `src/App.tsx:210-226`; `src/hooks/useGlobalShortcuts.ts:28-52`
- Hoje: Ctrl+P vai para Contas a Pagar (em vez de imprimir), Ctrl+F abre a paleta (em vez de buscar na página), Ctrl+N vai para Animais, Ctrl+T troca o tema, Ctrl+1 a 9 trocam de módulo (no navegador, trocam de aba). Vários não podem ser interceptados, o que dá comportamento diferente por navegador.
- Para o cliente: tenta imprimir um relatório e muda de tela.
- Correção: manter só Ctrl+K (paleta). Mover os demais para Alt+letra (Alt+1 a 9, Alt+N, Alt+P) ou para sequência "g" seguida da letra, e listar na paleta ("Atalhos"). Não chamar `preventDefault` em combinações reservadas do navegador.
- Critério de aceite: Ctrl+P abre a impressão; Ctrl+F busca na página; Ctrl+K abre a paleta.
- Esforço: P — Confiança: confirmada no código

### UX-06 — Edição simultânea não tem proteção
- Severidade: P2
- Tipo: lacuna funcional
- Onde: `src/hooks/useRecordLock.ts` (não é importado por nenhuma tela); tabela `record_locks` (RLS ligada, nenhuma policy)
- Hoje: o gancho de bloqueio existe e não é usado. A tabela não aceita leitura nem escrita de usuário. Dois usuários que editam o mesmo registro: o último a salvar sobrescreve o outro, sem aviso.
- Para o cliente: gerente e escritório editam o mesmo lote; uma alteração some.
- Correção: controle otimista, mais simples e seguro que bloqueio. Nos formulários de edição dos cadastros principais (animal, lote, pasto, parceiro, produto, conta a pagar/receber), enviar o `updated_at` lido e aplicar `.eq('updated_at', lido)` no `update`. Se nenhuma linha for afetada, avisar "Este registro foi alterado por outra pessoa. Recarregue para ver a versão atual." Garantir a coluna `updated_at` e o gatilho `set_updated_at` nessas tabelas. Apagar `useRecordLock.ts` e a tabela `record_locks`.
- Critério de aceite: abrir o mesmo lote em duas abas, salvar na primeira e depois na segunda: a segunda recebe o aviso e não sobrescreve.
- Esforço: M — Confiança: confirmada no código

### UX-07 — A fazenda ativa não é lembrada e o seletor mistura conceitos
- Severidade: P2
- Tipo: usabilidade
- Onde: `src/contexts/TenantContext.tsx:90-92`, `:137-148`, `:405-410`; `src/components/Sidebar/Sidebar.tsx:641` e `:657`
- Hoje: a cada recarga a fazenda ativa volta a ser a primeira da lista (sem ordenação definida). Só o modo global é lembrado. O seletor se chama "Mudar Unidade Ativa", mas escolhe fazenda (em Empresas & Fazendas, "unidade" é a empresa). Com uma única fazenda, "Visão Global" continua sendo oferecida e desliga a criação de registros (`canCreate` falso).
- Para o cliente: com três fazendas, a cada F5 precisa escolher a fazenda de novo; lançar na fazenda errada é fácil.
- Correção: guardar `tauze_active_farm_{tenantId}` no `localStorage` em `setActiveFarm` e restaurar em `fetchData` se o id ainda existir na lista; ordenar por nome; título "Fazenda ativa"; esconder "Visão Global" quando `farms.length === 1`; em Visão Global, as telas que não criam registro mostram no botão "Novo" a dica "Escolha uma fazenda para lançar".
- Critério de aceite: escolher a Fazenda B e recarregar mantém a Fazenda B; conta com uma fazenda não mostra "Visão Global".
- Esforço: P — Confiança: confirmada no código

### UX-08 — Mensagens de erro técnicas chegam ao usuário
- Severidade: P2
- Tipo: usabilidade
- Onde: `src/pages/Auth/Login.tsx:172`; `ApprovalCenter.tsx` (`❌ Erro ao aprovar: ${err.message}`); `useUserManagementState.tsx:636`; funções do banco (`PERIOD_CLOSED`, `AUTO_LOCKED`); recusas de `fn_pode_modulo` ("new row violates row-level security policy")
- Hoje: várias telas repassam `error.message` do Supabase. Exemplos: "Invalid login credentials", "new row violates row-level security policy for table …", "PERIOD_CLOSED". Depois do trial vencido (SAAS-05) e com tenant em modo consulta (SAAS-06), isso vira o erro mais comum do sistema.
- Para o cliente: não entende o que fez de errado nem como resolver.
- Correção: criar `src/utils/erros.ts` com `mensagemAmigavel(err)`: por código (`42501`/RLS → "Você não tem permissão para esta ação, ou sua assinatura está em modo consulta."; `23505` → "Já existe um registro com esses dados."; `23503` → "Este registro está em uso e não pode ser excluído."; `PGRST116` → "Registro não encontrado."), por `hint` (`PERIODO_FECHADO`), por texto do Auth ("Invalid login credentials" → "E-mail ou senha incorretos."; "Email not confirmed" → "Confirme seu e-mail pelo link que enviamos.") e por rede ("Sem conexão. Tente de novo."). Para RLS, quando `tenant.status !== 'ativo'` ou o trial venceu, acrescentar "Regularize em Administração › Assinatura." Aplicar primeiro em Login, Usuários, Aprovações, Empresas & Fazendas e Assinatura; depois em todo `toast.error(…err.message)` (regra de lint para proibir `err.message` direto em `toast.error`).
- Critério de aceite: senha errada mostra "E-mail ou senha incorretos."; gravar com trial vencido mostra a frase de assinatura, não a do Postgres.
- Esforço: M — Confiança: confirmada no código

### UX-09 — Ajuda e suporte: só um link de e-mail
- Severidade: P2
- Tipo: lacuna funcional
- Onde: `src/components/Layout/Header.tsx:50-52` e `:131-133`
- Hoje: o botão "Ajuda & Suporte" abre `mailto:suporte@tauze.com.br`. Não há central de ajuda, vídeos, guia por tela nem conversa. A landing promete "atendimento humano por WhatsApp".
- Para o cliente: sem ajuda no momento da dúvida; o `mailto:` nem abre em computador sem programa de e-mail.
- Correção: o botão abre um painel lateral com: (1) "Falar no WhatsApp" (`https://wa.me/{system_settings.landing_whatsapp}?text=…` com tenant e tela atual); (2) "Como fazer" — artigos em Markdown em `public/ajuda/{rota}.md`, carregados pela rota atual, começando pelas 10 tarefas do primeiro dia; (3) "Primeiros passos" (reabre o componente de SAAS-15); (4) e-mail como reserva. Mostrar a versão do sistema no rodapé do painel.
- Critério de aceite: em `/bovinocultura/pesagem`, a ajuda abre o artigo de pesagem e o WhatsApp abre com a mensagem preenchida.
- Esforço: M — Confiança: confirmada no código

### UX-10 — Uso em celular de 380 px nas telas de administração e assinatura
- Severidade: P2
- Tipo: usabilidade
- Onde: `src/styles/mobile.css` (um único bloco `@media (max-width: 767px)`); `src/pages/Admin/TenantBilling.tsx:612-630` e `:759-761` (cartões com `minmax(320px, 1fr)`, faixa do plano em linha com `padding: 40px`); `src/pages/Auth/TenantRegistration.tsx` e `OnboardingWizard.tsx` (`position: fixed; overflow: hidden`)
- Hoje: o esqueleto (menu em gaveta, cabeçalho) está preparado para celular. As telas de administração usam estilos em linha com larguras mínimas fixas e linhas sem quebra; a de assinatura tem grade com mínimo de 320 px dentro de contêiner com margens, o que estoura em 380 px. Cadastro e assistente usam tela fixa sem rolagem: com o teclado aberto, o botão final pode ficar inalcançável.
- Para o cliente: o dono costuma pagar a assinatura e convidar gente pelo celular.
- Correção: (1) `TenantBilling`: grade `minmax(min(100%, 280px), 1fr)`; faixa do plano com `flex-wrap: wrap` e `padding: clamp(16px, 4vw, 40px)`. (2) Cadastro e assistente: trocar `position: fixed; overflow: hidden` por `min-height: 100dvh; overflow-y: auto`. (3) Passar as cinco telas mais usadas no celular (cadastro, login, assinatura, usuários, aprovações) pelo teste do roteiro abaixo e corrigir o que estourar.
- Critério de aceite: em 380 × 800, as cinco telas não têm rolagem horizontal e todo botão principal é alcançável com o teclado aberto.
- Esforço: M — Confiança: suspeita (lido no código; não renderizado)

### UX-11 — Integrações e API: não há porta de entrada para terceiros
- Severidade: P2
- Tipo: lacuna funcional
- Onde: `supabase/functions` (só funções internas); `src/contexts/ScaleContext.tsx:455-469` (balança por Bluetooth/serial no navegador); nenhuma tabela de chaves de API ou de webhooks de saída
- Hoje: existem leitura de balança pelo navegador e importação de planilha de animais e de XML de nota. Não existem: API pública com chave por cliente, webhooks de saída, exportação para contabilidade (Domínio, Alterdata, SPED), integração bancária (a landing cita Open Finance; ver tabela), leitura de bastão RFID fora da tela de pesagem, aplicativo nativo.
- Para o cliente: o contador externo pede o arquivo para importar no sistema dele; a fazenda maior quer ligar o BI.
- Correção (ordem sugerida): (1) exportação contábil — relatório "Lançamentos para a contabilidade" (CSV com data, conta, histórico, valor, CPF/CNPJ, documento, por competência e por caixa), acessível ao perfil Contador; (2) importação de extrato OFX na conciliação (substitui a promessa de Open Finance no curto prazo); (3) API de leitura — tabela `api_keys (tenant_id, nome, hash, escopos, ultimo_uso, revogada_em)`, Edge Function `api-v1` com `GET /animais`, `/pesagens`, `/contas-pagar`, `/contas-receber`, chave no cabeçalho, limite de requisições, tela "Integrações" na Administração para criar e revogar chaves; (4) webhooks de saída (animal criado, pesagem, título pago) em fase posterior.
- Critério de aceite: o contador baixa o CSV do mês sem acesso de escrita; uma chave criada na tela lê `GET /api-v1/animais` e é recusada depois de revogada.
- Esforço: G — Confiança: confirmada no código

### UX-12 — Idioma, moeda e unidades
- Severidade: P3
- Tipo: lacuna funcional
- Onde: `package.json` (sem biblioteca de tradução); textos fixos em português
- Hoje: só português do Brasil, real e unidades brasileiras (arroba de 15 kg, hectare). Para gado de corte no Brasil é adequado.
- Para o cliente: nenhum problema no mercado-alvo. Só importa para vender no Paraguai, na Bolívia ou no Uruguai.
- Correção: não fazer agora. Registrar a decisão. Se entrar no plano: adotar `react-i18next`, extrair textos por módulo e parametrizar moeda e peso da arroba por tenant.
- Critério de aceite: decisão registrada em `docs/adr/`.
- Esforço: G — Confiança: confirmada no código

## Promessa x entrega

| O que a landing ou o plano promete | Existe? | Achado |
|---|---|---|
| "Teste gratuito de 14 dias, sem cartão" (`TenantRegistration.tsx:562-567`, `:665`) | Parcial: o cadastro é livre, mas o fim do teste não é tratado na tela e não há como pagar | SAAS-05, SAAS-01 |
| "Usuários e Animais Ilimitados no Trial" (`PricingSection.tsx:301`) | A conferir: os gatilhos aplicam `users_limit` e `animals_limit` do plano "Plano Prenhez (Trial 14 Dias)" se forem maiores que 0 | teste ao vivo nº 7 |
| Preço com desconto de campanha (`PricingSection.tsx:94`, `:417`) | Não: a cobrança usa o preço cheio | SAAS-17 |
| "Funciona sem internet… todas as pesagens RFID, abastecimentos e registros de campo" (`FAQSection.tsx:17-18`) | Parcial: 5 operações da Bovinocultura + checklist da Frota; abastecimento não | UX-03 |
| "Open Finance com BB, Itaú, Bradesco, Sicredi, Cresol e BTG" (`FAQSection.tsx:21-22`; `FeaturesSection.tsx:79`) | Não: não há integração bancária no código | UX-11 |
| "NF-e, CT-e e MDF-e… gerada automaticamente" (`FAQSection.tsx:33-34`) | Não: não há emissão na SEFAZ (ver bloco de Vendas); a validade do certificado é inventada | ADM-07 |
| "Agrícola & Solo: talhões, plantios, pulverizações" (`FeaturesSection.tsx:63-64`) | Não: não há módulo agrícola nem rota | retirar da landing |
| "Frota & Diesel: telemetria" (`FeaturesSection.tsx:68-69`) | Não: o termo já foi retirado das telas (commit `f054879`); ficou na landing | retirar da landing |
| "LCDPR: geração automática" (`FeaturesSection.tsx:93-94`) | Parcial: a tela se declara "pré-visualização" e o arquivo não passou pelo validador da Receita | bloco Financeiro |
| "Gestão de acessos por cargos/fazendas… MFA e bloqueio por IP (System Guard)" (`FeaturesSection.tsx:83-84`) | Parcial: perfis e MFA sim; restrição por fazenda e bloqueio por IP não são aplicados | ADM-01, ADM-03 |
| "É possível gerenciar múltiplas fazendas… comparar desempenho" (`FAQSection.tsx:25-26`) | Parcial: várias fazendas e visão global sim; comparação entre fazendas não vi; restrição por usuário não | ADM-01, UX-07 |
| "App mobile incluído — Android e iOS" (`WorkflowSection.tsx:262-263`) | Não: é aplicação web instalável (PWA); não há aplicativo nas lojas | UX-03, UX-10 |
| "Dados 100% seus — backup automático, export completo a qualquer momento" (`WorkflowSection.tsx:257-258`) | Não: só exportação por tela | SAAS-10 |
| "Implantação em 7 dias — migração, treinamento e integrações incluídos" (`WorkflowSection.tsx:252-253`; `FAQSection.tsx:29-30`) | Serviço, não produto: não há assistente nem importação guiada além da planilha de animais | SAAS-15 |
| "Suporte sem chatbot — atendimento humano por WhatsApp" (`WorkflowSection.tsx:267-268`) | No produto, o botão de ajuda abre e-mail | UX-09 |
| "430+ fazendas ativas, 280.000+ animais monitorados, 87% de redução em planilhas, 240 h/mês" (`FeaturesSection.tsx:49-52`) | Números fixos no código | retirar ou comprovar |
| Depoimentos com valores ("desvio de R$ 38 mil", "94% de acerto na conciliação") (`FAQSection.tsx:47-57`) | Texto fixo no código | retirar ou comprovar |
| "IA + BI: alertas preditivos e recomendações" (`WorkflowSection.tsx:82-83`) | Parcial: há projeções e alertas por regra; não há modelo preditivo | ajustar o texto |
| "Cancelamento fácil a qualquer momento" (`TrialExpiredScreen.tsx:54-55`) | Não: não há tela de cancelamento | SAAS-10 |
| "Pagamento seguro processado direto pelo Elite ERP" (`TrialExpiredScreen.tsx:54`) | Não: checkout simulado; nome de marca errado | SAAS-04, SAAS-24 |

Recomendação geral para a landing: publicar só o que o produto entrega hoje. Publicidade com função inexistente é passível de reclamação por oferta enganosa (Código de Defesa do Consumidor, art. 37).

## Precisa de teste ao vivo

Cuidados: usar o tenant QA (`ad7620c4-…`), nunca o tenant real. **Não clicar em "MUDAR PARA {plano}" fora do tenant QA** (grava o plano na hora). Conferir se o navegador não está com `saas_impersonate_tenant_id` no `localStorage` antes de cada roteiro.

1. **Troca de plano concede o plano e falha (SAAS-01).** Tenant QA, ADMIN → Administração › Assinatura & Planos › aba Plano & Upgrade → "MUDAR PARA" um plano diferente. Esperado pelo código: aviso de erro com texto sobre `payment_id`; ao recarregar, o plano exibido já é o novo; em Histórico de Faturas, as pendentes anteriores estão "cancelado". Anotar o plano original para restaurar.
2. **Trial sem muro e com gravação recusada (SAAS-05).** Criar conta nova em `/cadastro` com e-mail descartável. Conferir se o painel mostra algum aviso de dias restantes (esperado: nenhum). Para simular o 15º dia sem alterar o banco: usar um tenant de teste criado há mais de 14 dias que ainda esteja no plano trial; tentar salvar um animal. Esperado: erro técnico de RLS e nenhuma tela de upgrade.
3. **Dono de cliente abre o painel do SaaS (SAAS-11).** Com o ADMIN do tenant QA (não super admin), digitar `/saas/tenants`. Esperado: o painel abre; a lista de tenants mostra só o próprio; a aba Planos mostra todos os planos, inclusive não públicos; a aba Saúde mostra os indicadores.
4. **Não administrador em Visão Global (UX-01).** Entrar como o Operador QA (perfil em formato de objeto) → menu lateral › seletor de fazenda › "Visão Global" → abrir Bovinocultura › Animais. Esperado: lista não carrega e o console mostra `permissions.includes is not a function`. Voltar para uma fazenda específica ao terminar (o modo fica salvo no navegador).
5. **Fazendas permitidas sem efeito (ADM-01).** No tenant QA, criar uma segunda fazenda; editar o Operador QA e marcar só a primeira. Entrar como o Operador: o seletor mostra as duas? Escolher a segunda e abrir Animais: carrega? Esperado: sim nos dois casos.
6. **Mesma pessoa aprova todos os níveis (ADM-02).** Como ADMIN do tenant QA: Aprovações › Nova regra (Financeiro, mínimo 100, 2 níveis). Pedir ao Operador que lance uma conta a pagar de R$ 500 em Financeiro › Contas a Pagar. Voltar como ADMIN e clicar em Aprovar duas vezes. Esperado: aprovado nos dois níveis pela mesma pessoa. Depois, lançar pela nota de entrada (Compras › Notas Fiscais de Entrada) um título de R$ 500: entra na fila? Esperado: não.
7. **Limites no trial (promessa "ilimitado").** Em conta nova em trial, convidar um segundo e um terceiro usuário e cadastrar animais. Se aparecer "Limite de N usuário(s) atingido para o plano Plano Prenhez…", a landing está errada (ou o plano precisa de limite 0).
8. **Cadastro com confirmação de e-mail (SAAS-14).** Criar conta por e-mail e observar: entra direto no painel ou volta ao login sem explicação? Em seguida, cadastro pelo Google com conta nunca usada: cai no assistente; concluir e ver se termina no painel (o código manda para `/dashboard`).
9. **Primeiro acesso exige MFA (SAAS-13).** Na conta recém-criada, verificar se a primeira tela é `/mfa-enroll` e se há como adiar.
10. **Menu por plano (UX-02).** Em tenant cujo plano tem lista de módulos, abrir Financeiro & Banco e conferir se "Fluxo de Caixa" e "LCDPR" aparecem. Se não aparecerem, digitar `/financeiro/fluxo`: a tela abre.
11. **Suspensão (SAAS-06).** No painel SaaS, suspender o tenant QA. Entrar como ADMIN do QA: aparece a sobreposição "ACESSO SUSPENSO"; clicar em "REGULARIZAR AGORA" (esperado: nada). Reativar ao terminar.
12. **Celular 380 px (UX-10).** Com a janela em 380 × 800: `/cadastro` (preencher até o botão com o teclado aberto), `/login`, `/admin/assinatura` (rolagem horizontal?), `/admin/usuarios` (abrir o formulário de convite), `/admin/aprovacoes`.
13. **Offline (UX-03).** Em aparelho real: abrir Pesagens com sinal, ligar o modo avião, lançar pesagem em lote, depois tentar Sanidade e Abastecimento sem ter aberto antes. Religar o sinal e conferir o indicador de fila.
14. **Excluir fazenda (ADM-09).** No tenant QA, criar fazenda vazia com uma conta bancária vinculada e excluir: a conta bancária some junto? Tentar excluir a fazenda com animais: aparece alguma mensagem?
15. **Edge Functions implantadas.** No painel do Supabase, listar as funções e conferir se `saas-payment-webhook` e `saas-process-payment` estão publicadas e para onde apontam os webhooks do Asaas, Stripe e Pagar.me (SAAS-02, SAAS-03, SAAS-04).
