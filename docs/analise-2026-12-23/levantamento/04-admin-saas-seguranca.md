# 04 — Administração do tenant, camada SaaS e segurança

Auditoria do zero (código + retrato atual do banco). Somente leitura; nada foi executado contra o banco.
IDs: ADM- (administração do tenant), SAAS- (camada SaaS), SEG- (segurança/isolamento).

## Achados

### SAAS-01 — P0 — Assinante com recorrência no gateway que para de pagar nunca fica inadimplente

- Evidência: `process_billing_status` (só gera fatura local quando `gateway_ids->'assinatura' IS NULL`; `somente_leitura`/`suspenso` dependem de `fn_tenant_dias_em_atraso`, que lê só `saas_invoices` pendente/atrasada); `fn_saas_processar_evento` (evento `atrasado` de cobrança recorrente não acha fatura local — a 1ª já está `pago` — e termina em `sem_correspondencia`); `fn_pode_modulo` não olha `valid_until`. Confirmado no código.
- Hoje: cartão recusado ou Pix/boleto recorrente não pago na 2ª mensalidade em diante → o evento é descartado, `valid_until` vence e a conta segue `ativo` com escrita liberada por tempo indeterminado.
- Deveria: cobrança vencida da recorrência precisa gerar a mesma régua (somente consulta em 7 dias, suspensão em 30). É a receita do SaaS.
- Correção: (1) em `fn_saas_processar_evento`, quando `p_tipo='atrasado'`, não houver fatura local e o tenant for achado por `gateway_ids->'assinatura'` (subscriptionId/customerId), inserir `saas_invoices` `kind='assinatura'`, `status='atrasado'`, `due_date` = vencimento informado pelo gateway, `payment_id` = id da cobrança, `gateway_payment_ids` preenchido (o `pago` posterior casa por id e estende `valid_until`, pois `v_extend` já vale para `assinatura`); passar o vencimento nos normalizadores de `_shared/cobranca.ts`. (2) Rede de segurança em `process_billing_status`: tenant não-trial, com recorrência, `valid_until < now() - 3 dias` e sem fatura aberta → gerar a fatura `atrasado` com `due_date = valid_until::date` e valor `fn_saas_valor_do_ciclo`.
- Como verificar: tenant de teste com `gateway_ids.assinatura` e `valid_until` de 40 dias atrás; rodar `process_billing_status()` em transação com rollback: status deve virar `suspenso`. Enviar webhook `PAYMENT_OVERDUE` de uma 2ª cobrança no sandbox e conferir a fatura criada.

### SAAS-02 — P1 — O próprio cliente aumenta o limite de animais do plano ("tolerância")

- Evidência: `enforce_tenant_animal_limit` e `limite_animais_status` somam `fn_pecuaria_parametro(tenant,'toleranciaLimiteAnimais',0,100000,0)`, lido de `fazendas.configuracoes` da 1ª fazenda; `src/pages/Admin/BovinoculturaSettingsTab.tsx:34-38,1055` expõe o campo (máx. 100000) e grava por update direto em `fazendas` (linhas 236-239). Confirmado no código.
- Hoje: no plano de N cabeças, o admin digita tolerância 100000 e cadastra sem limite.
- Deveria: tolerância comercial é decisão da plataforma, não do cliente; limite de cabeças é a principal métrica de preço em ERP pecuário.
- Correção: nova migration: mover a tolerância para `saas_plans.settings->>'tolerancia_animais'` (ou `tenants.settings`, protegido em `tenants_protege_colunas`) e usar essa fonte nas duas funções; remover o campo de `BovinoculturaSettingsTab.tsx` (mapa `LIMITES`, default e lista de inputs).
- Como verificar: gravar `configuracoes.pecuaria.toleranciaLimiteAnimais=999` e tentar cadastrar acima do limite: deve recusar.

### SAAS-03 — P1 — `saas-create-checkout` cancela a fatura vencida e reativa o inadimplente sem pagamento

- Evidência: `supabase/functions/saas-create-checkout/index.ts` → `iniciarCobrancaDePlano(req,'assinatura')` (`_shared/cobranca-edge.ts:224-339`) não chama `fn_saas_calcular_troca_plano` nem confere atraso; `_shared/gateways.ts:830-831,883-884,1130-1131` cancela as faturas abertas `troca_plano/assinatura/upgrade` (inclusive `atrasado`); `process_billing_status` reativa quem não tem fatura vencida (`fn_tenant_reavaliar_status`) e não regenera a do ciclo (o `NOT EXISTS` ignora o status da fatura cancelada). Confirmado no código.
- Hoje: a tela usa só `saas-change-plan` (que bloqueia com atraso), mas um admin do cliente pode chamar `saas-create-checkout` pela API (ou iniciar "cartão" sem concluir): a dívida some e a conta volta a `ativo` à noite; repetindo a cada ~30 dias nunca paga.
- Deveria: dívida só se extingue por pagamento, baixa ou perdão do dono do SaaS.
- Correção: em `iniciarCobrancaDePlano`, responder 409 se `fn_tenant_dias_em_atraso(tenant)` não for nulo (ou apagar a função, que a tela não usa); em `substituirFaturasAbertas`, nunca cancelar fatura `assinatura`/`manual` com `status='atrasado'` ou `due_date < hoje`.
- Como verificar: tenant com fatura vencida há 40 dias; POST em `saas-create-checkout` deve devolver 409 e a fatura continuar `atrasado`.

### SEG-01 — P1 — Senha do SAAS_ADMIN sem 2º fator basta para exportar/cancelar a conta de qualquer cliente

- Evidência: `fn_pode_modulo` retorna TRUE para `role='SAAS_ADMIN'` antes da checagem de MFA; `_shared/exigir-admin-tenant.ts:30-43` só confere papel no perfil (sem `aal2`, sem sessão de suporte); usado por `tenant-export`, `saas-cancel-subscription`, `saas-change-plan`, `saas-addon-subscribe`, `saas-pay-invoice`; `chamadorEhSaasAdmin` (`cobranca-edge.ts:95`) idem (`saas-sync-recorrencia`). Confirmado no código.
- Hoje: token `aal1` (só senha) do dono baixa o ZIP completo de qualquer tenant ou cancela a assinatura; o banco exige `aal2` (`auth_helpers.is_saas_admin`), as Edge Functions não.
- Deveria: mesma regra do banco: MFA e, para dados de cliente, sessão de suporte com motivo (como já faz `admin-invite-user`).
- Correção: em `exigirAdminDoTenant`, quando o chamador for SAAS_ADMIN e `tenantId` diferente do próprio, chamar com `asUser` uma RPC que devolva `auth_helpers.is_saas_admin()` (aal2) e `fn_suporte_sessao_vigente(tenantId)`; negar 403 se falso. Em `chamadorEhSaasAdmin`, exigir `is_saas_admin()`. Em `fn_pode_modulo`, trocar o retorno antecipado por `IF auth_helpers.is_saas_admin()`.
- Como verificar: logar o super admin sem informar o TOTP e chamar `tenant-export` de um cliente: 403.

### ADM-01 — P1 — Não dá para remover usuário (nem excluir a própria conta) que já movimentou gado, embarcou ou fechou período

- Evidência: FKs sem `ON DELETE` para `auth.users` em `historico_movimentacao_animal.user_id`, `romaneios.created_by`, `romaneio_historico.usuario_id`, `periodos_contabeis.fechado_por/reaberto_por`, `reformas_pasto/reforma_etapas.created_by` (constraints.txt); `assign_animals` e `trg_animal_lote_historico` gravam `auth.uid()`; `admin_remover_membro` e `lgpd_excluir_minha_conta` fazem `DELETE FROM auth.users`. Confirmado no código.
- Hoje: "Remover" o vaqueiro que já apartou lote falha com erro técnico de chave estrangeira (a transação inteira volta).
- Deveria: desligamento de peão é rotina em fazenda; a trilha deve ficar (autor anonimizado) e o acesso sair.
- Correção: migration recriando essas FKs (e `saas_suporte_sessoes.admin_id`, `saas_audit_logs.admin_id`) com `ON DELETE SET NULL` (conferir colunas anuláveis e gatilhos que barrem o UPDATE), ou trocar o delete do login por `banned_until='infinity'` quando houver histórico.
- Como verificar: usuário de teste move um animal entre lotes; admin o remove: deve concluir.

### ADM-02 — P1 (mesmo achado do FIN-01, corrigir uma vez só) — Título aguardando (ou recusado na) alçada pode ser pago parcialmente

- Evidência: `fn_conta_pagar_exige_aprovacao` só barra a mudança de status para `PAGO`; `financeiro_baixar_parcial` não consulta `approval_queue` e mantém `PENDENTE` enquanto há saldo. Confirmado no código.
- Hoje: dá para pagar 99,99% de um título não aprovado, com débito real no banco.
- Deveria: alçada vale para qualquer saída de dinheiro.
- Correção: em `financeiro_baixar_parcial` (quando `v_tipo='PAGAR'`), antes do movimento, aplicar o mesmo `EXISTS` de `fn_conta_pagar_exige_aprovacao` (inclusive por `grupo_parcelas`); ou um gatilho BEFORE INSERT em `titulos_baixas`.
- Como verificar: regra de alçada de Contas a Pagar, título acima do mínimo, tentar baixa de R$ 1: deve recusar.

### SAAS-04 — REFUTADO ao vivo: existe o job notify_avisos — E-mails do ciclo de vida (fim do teste, fatura, atraso, suspensão) sem agendamento no repositório

- Evidência: `supabase/functions/notify/index.ts` depende de agendador externo com `x-cron-secret`; há `cron.schedule` para várias rotinas nas migrations, nenhuma chama `notify`. Hipótese a testar ao vivo (`SELECT jobname, command FROM cron.job`; `SELECT max(created_at) FROM notificacoes_enviadas`).
- Hoje: se não houver job externo, o teste acaba e a fatura vence sem aviso.
- Deveria: aviso de fim de teste e de cobrança é condição de conversão e de cobrança justa.
- Correção: migration com `cron.schedule('saas-notify', '0 12 * * *', ...)` chamando `/functions/v1/notify` com o segredo do Vault (mesmo molde de `alertas-operacionais-push`, `20270425100000`); configurar `EMAIL_API_KEY`/`EMAIL_FROM`.
- Como verificar: criar fatura pendente de teste e conferir o e-mail e a linha em `notificacoes_enviadas`.

## P2 / P3 (uma linha)

- SAAS-05 P2 — estorno/chargeback de mensalidade só marca `estornado`: `valid_until` continua estendido e nada bloqueia (`fn_saas_processar_evento`, ramo `estornado`). Confirmado.
- SAAS-06 P2 — `saas_plans.companies_limit` e `storage_gb` são cadastrados/vendidos (PlanForm) e não têm trava no servidor (`unidades` sem gatilho de limite). Confirmado.
- SAAS-07 P2 — usuário inativado continua ocupando vaga do plano (`enforce_tenant_user_limit` e excedentes contam todos os `tenant_membros`). Confirmado.
- SAAS-08 P2 (LGPD) — conta em teste (ou nunca paga) não tem como se excluir: `tenant_agendar_exclusao` exige `cancelado` e o cancelamento exige assinatura paga; a única admin também não exclui o próprio login. Confirmado.
- SAAS-09 P2 — onboarding (`create_initial_tenant_and_farm`) recebe o telefone e não grava; não grava UF na fazenda/unidade (cobrança usa o celular da matriz). Confirmado.
- ADM-03 P2 — convite de e-mail novo: o e-mail sai antes da checagem do limite de usuários; estourando, o login é apagado e o link enviado morre (`admin-invite-user`). Confirmado.
- ADM-04 P2 — convite vincula sem aceite quem tem login mas ainda não criou empresa (ramo "sem organização" de `admin-invite-user`): a pessoa entra na conta de quem convidou. Confirmado.
- ADM-05 P2 — tela de Auditoria edita registros direto (`AuditLog.tsx:990-1347`), inclusive formulário genérico de colunas cruas com IDs e `upsert` (l.1347); RLS e gatilhos protegem parte, mas pula regras de tela/RPC (ex.: status e valor de pedido de venda). Trocar por link para o módulo. Confirmado.
- ADM-06 P2 — `admin_billing:write` (modelo de perfil "Financeiro") permite exportar TODAS as tabelas da empresa, cancelar a assinatura e agendar exclusão (`tenant-export`, `saas-cancel-subscription`, `tenant_agendar_exclusao`). Exigir papel ADMIN nessas três. Confirmado.
- ADM-07 P2 — `admin_set_user_ban(false)` limpa `banned_until` mesmo que o bloqueio tenha vindo do super admin (`suspend_user_account`). Confirmado.
- ADM-08 P2 — trilha não cobre `tenant_membros` (inativação), `api_keys` e `tenants` (sem gatilho de auditoria). Confirmado em gatilhos.txt.
- SEG-02 P2 — funções DEFINER sem conferência de tenant executáveis por `authenticated`: `fn_custo_medio_em`, `fn_reposicao_item`, `fn_nota_fator_desconto`, `fn_addon_total`, `fn_periodo_contabil_exigir`, e com escrita `recalcular_fase_reprodutiva` e `fn_solicitacao_recalcula` (exigem UUID de outro cliente). Adicionar `pode_acessar_tenant` ou REVOKE. Hipótese a testar (grants reconstruídos das migrations).
- SEG-03 P3 — `secure-login` é contornável pela API de Auth (depende do rate limit do Supabase); usa `ilike` com o e-mail informado; política de senha (`min_8_chars` etc.) só no cliente.
- SEG-04 P3 — `profiles_self` é `FOR ALL`: o usuário pode apagar o próprio perfil pela API (inclusive o único admin) e abrir novo teste. Hipótese (há políticas fora das migrations).
- SEG-05 P3 — a exportação inclui `api_keys.hash` (o filtro de colunas não pega "hash").

## Integrações verificadas

- Webhook Asaas/Pagar.me/Stripe autentica e é idempotente → `fn_saas_processar_evento`: OK (exceto atraso de recorrência: FALHA, SAAS-01).
- Checkout/troca de plano (plano só muda com pagamento; downgrade confere uso): OK via `saas-change-plan`; `saas-create-checkout`: FALHA (SAAS-03).
- Status do cliente/teste vencido → escrita bloqueada no servidor (`fn_pode_modulo`): OK; leitura bloqueada na suspensão: OK.
- Plano → módulos (escrita) e limites (animais, usuários, fazendas, depósitos, produtos, máquinas): OK com ressalvas (SAAS-02, 06, 07).
- Convite → perfil/cargo/fazendas validados no servidor, sem conceder além do próprio: OK.
- Alçada → Contas a Pagar: FALHA na baixa parcial (ADM-02); decisão via `aprovacao_decidir` (autoaprovação, etapa, prazo): OK no código.
- Importação de cadastros (RPC SECURITY INVOKER, RLS vale): OK.
- API por chave (`api-v1`): hash, escopo, limite por minuto e filtro por tenant: OK.
- Exclusão definitiva (cancelado + agendado, só serviço, arquiva faturas): OK no código.
- Remoção de usuário/LGPD: FALHA (ADM-01). E-mails do ciclo: não verificado (SAAS-04).

## Pontos fortes a preservar

- Permissões no servidor (`fn_pode_modulo`) com status da conta, teste, plano, MFA, IP bloqueado e manutenção; gatilhos contra escalada de privilégio em `profiles`/`perfis_usuario`.
- Sessão de suporte com motivo e prazo, política restritiva ao super admin e trilha própria.
- Usuário desativado perde acesso na hora (`db_pre_request`).
- Proteção de colunas de cobrança em `tenants`; proteção do último administrador; convite com aceite para quem já é de outra organização.
- Funções DEFINER sem acesso anônimo por padrão; buckets privados com pasta por tenant; CSV da exportação protegido contra fórmula.

## Testes ao vivo sugeridos (tenant de teste, com rollback/sandbox)

1. 2ª cobrança recorrente vencida no sandbox Asaas (SAAS-01). 2. Checkout direto com fatura vencida (SAAS-03).
2. Remover usuário que moveu animais (ADM-01). 4. Baixa parcial de título em alçada (ADM-02).
3. `tenant-export` com token aal1 de super admin (SEG-01). 6. `cron.job` e `notificacoes_enviadas` (SAAS-04).
4. Com token de um tenant, ler/gravar IDs de outro em `fazendas`, `perfis_usuario`, `profiles`, `tenants` e nas funções do SEG-02; conferir `pg_policies` (há políticas que não estão nas migrations).
5. Conferir se todos os planos listam "Administração" em `modules` (senão a tela de assinatura fica atrás de "upgrade").

## Limites desta auditoria

Políticas e grants foram reconstruídos das migrations (parte é criada dinamicamente ou fora delas). Painel super admin, identidade visual e configurações gerais foram vistos só superficialmente.
