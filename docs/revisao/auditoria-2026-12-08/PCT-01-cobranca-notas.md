# PCT-01 · Cobrança confiável — notas de implantação

Pacote: SAAS-01, SAAS-02, SAAS-03, SAAS-04, SAAS-07 · decisão D-01 (Asaas + Pagar.me, roteamento por forma com reserva).

## Como funciona agora

1. **Troca de plano / primeira assinatura** (`saas-change-plan`, `saas-create-checkout`): o cliente escolhe a forma
   (Pix, boleto ou cartão). A função grava a fatura `pendente` (`kind` = `troca_plano`/`assinatura`, `target_plan_id`),
   chama o gateway roteado (principal → reserva) e guarda os ids na MESMA fatura. **`tenants.plano` não muda**: só
   `tenants.plano_pendente`. Se todos os gateways falharem a fatura vira `cancelado` com o motivo.
2. **Cartão**: sempre página hospedada do gateway (fatura do Asaas / link de pagamento do Pagar.me). O número do
   cartão nunca passa pelo navegador da Tauze nem pelo servidor. `saas-process-payment` foi apagada.
3. **Webhook** (`saas-webhook-receiver`, único): valida o gateway (Asaas: header `asaas-access-token`; Pagar.me:
   `X-Hub-Signature` HMAC do corpo; Stripe legado: `stripe-signature`), normaliza o evento e chama
   `fn_saas_processar_evento` — uma transação que: registra o evento em `saas_webhook_events` (reenvio = `duplicado`),
   acha a fatura, marca `pago` + `paid_at`, aplica o plano pendente, avança `valid_until` (+1 mês, +12 se anual),
   reativa o tenant, grava `saas_audit_logs` e, se a assinatura mudou de gateway, devolve a antiga para cancelar.
   Também trata atraso (`atrasado`), estorno (`estornado`) e assinatura cancelada (`settings.assinatura_cancelada_em`).
4. **"Pagar agora"** (`saas-pay-invoice`, corpo `{ invoice_id, forma? }`): reabre o MESMO pagamento (mesmo QR Code),
   sem criar fatura; fatura lançada à mão gera cobrança avulsa na própria fatura.
5. **Painel do dono** (Administração › Configurações › Gateways): principal + reserva por forma. Stripe saiu da tela
   (`MOSTRAR_STRIPE = false` em `GatewaySettingsPage.tsx`; código mantido).

## Migration

`supabase/migrations/20261219100000_cobranca_confiavel.sql` — aplicar com:

```powershell
npx supabase db query --linked -f supabase/migrations/20261219100000_cobranca_confiavel.sql
```

Cenário SQL (termina em RAISE = rollback): `supabase/tests/cenario_cobranca_pct01.sql` — 18 verificações, todas OK
no ensaio de 09/12/2026 (migration + cenário concatenados, nada ficou gravado).

## Segredos (somente `supabase secrets set`, nunca no código/chat)

| Segredo                  | Para quê                                                                                  |
| ------------------------ | ----------------------------------------------------------------------------------------- |
| `ASAAS_API_KEY`          | chave da API do Asaas (sandbox para teste)                                                |
| `ASAAS_API_URL`          | `https://sandbox.asaas.com` (teste) ou `https://api.asaas.com` (produção)                 |
| `ASAAS_WEBHOOK_TOKEN`    | token que você cadastra no webhook do Asaas (32+ caracteres, não pode ser a chave da API) |
| `PAGARME_SECRET_KEY`     | chave secreta do Pagar.me (`sk_…`; usar a de teste no sandbox)                            |
| `PAGARME_WEBHOOK_SECRET` | segredo usado no HMAC do webhook do Pagar.me                                              |
| `PAGARME_API_URL`        | opcional; padrão `https://api.pagar.me/core/v5`                                           |

Webhooks nos painéis dos gateways: URL `https://<projeto>.supabase.co/functions/v1/saas-webhook-receiver`.
Asaas: eventos de cobrança (recebida, confirmada, vencida, estornada) e de assinatura (removida/inativada).
Pagar.me: `order.paid`, `charge.paid`, `invoice.paid`, `charge.payment_failed`, `charge.refunded`, `subscription.canceled`.
Depois, em Administração › Gateways, **ligar** Asaas e Pagar.me (hoje os dois estão desligados no banco; sem isso
nenhuma cobrança é gerada — a função responde "Nenhum meio de pagamento está ativo").

## Edge Functions

Publicar (autorização do dono): `saas-webhook-receiver`, `saas-change-plan`, `saas-create-checkout`, `saas-pay-invoice` (nova).
Apagar: `saas-process-payment` (publicada v2 — recebia o número do cartão); `saas-payment-webhook` nunca foi publicada.

## Pendente de confirmação no sandbox (sem chave nesta sessão)

- Corpo do link de pagamento do Pagar.me para assinatura (`type: 'subscription'`, `cart_settings.recurrences`,
  `billing_day`) está em `montarPayloadLinkPagarme` (`_shared/gateways.ts`) — seguir a documentação v5 e ajustar
  se a API recusar. Há teste garantindo `billing_day ≤ 28`.
- Casamento do pagamento do link Pagar.me com a fatura: por ids de ordem/cobrança/link, por `metadata.invoice_id`
  e, em último caso, pelo CPF/CNPJ da fazenda (fatura em aberto daquele gateway).
- Cabeçalho/algoritmo da assinatura do webhook do Pagar.me (`X-Hub-Signature`, `sha1=`/`sha256=`).

## Complemento (a pedido do dono, 09/12/2026) — migration 2: `20261219110000_baixa_manual_e_conciliacao.sql`

- "Marcar como pago" do painel agora chama `fn_saas_baixar_fatura_manual` (só SAAS_ADMIN): mesma regra do webhook
  (plano pendente, validade, reativação, auditoria com o admin). Cobrança avulsa `manual` não estende a validade.
- Card "Pagamentos recebidos que não bateram com nenhuma fatura" na aba Faturamento (lê `saas_webhook_events`,
  policy só SAAS_ADMIN).
- A tela de gateways não pede mais chave de API e o salvar não grava chaves em `saas_gateway_settings` (as colunas
  continuam no banco, vazias; remover as colunas fica para uma limpeza futura).
- Cenário SQL: `supabase/tests/cenario_baixa_manual_pct01.sql` (5 verificações OK no ensaio).

## Problemas vistos e NÃO corrigidos (fora do escopo)

- `src/lib/stripe.ts`, `src/lib/pagarme.ts`, `PlanForm` (`stripePlanId`) seguem no repositório (Stripe só saiu da tela).
- Planos têm `asaas_plan_id`/`pagarme_plan_id` vazios; esta implementação cria a cobrança pelo valor, não por plano do gateway.
- Quando o plano muda por pagamento, o valor da assinatura nasce já no valor novo (nova assinatura) e a antiga é cancelada;
  add-on contratado depois não ajusta a assinatura do gateway (SAAS-08, PCT-02).

## Regra do dono: ninguém sai do site para pagar (09/12/2026)

- **Pix e boleto**: Asaas. QR Code e linha digitável aparecem no modal (o PDF do boleto é só documento, não página de pagamento).
- **Cartão**: Pagar.me, formulário no modal. O navegador troca os dados por um `card_token` direto no Pagar.me
  (`POST /core/v5/tokens?appId=<chave pública>`); a Edge Function recebe **só o token** (`saas-pay-invoice`, campo
  `card_token`) e cria o pedido (avulso) ou a assinatura (troca de plano / assinatura). O número do cartão não passa
  pelo servidor nem é guardado. O plano/validade só mudam quando o webhook confirmar o pagamento.
- `FORMAS_NO_SITE` (`_shared/cobranca.ts`) filtra o roteamento: não existe mais "reserva" de outro gateway para a mesma
  forma (a reserva mandaria o cliente para uma página hospedada). A tela do dono mostra um gateway por forma.
- **Segredo novo (Edge Function)**: `PAGARME_PUBLIC_KEY` (chave pública `pk_test_…`/`pk_…`), conferida contra o ambiente
  escolhido na tela (mesma trava da chave secreta). Sem ela o cartão responde 503 "indisponível, use Pix ou boleto".
- Faturas antigas com link externo (`payment_link`) não abrem mais em outra aba: pedem a forma de pagamento de novo.

### Validação ao vivo no sandbox (09/12/2026)

- **Cartão aprovado de ponta a ponta**: formulário no site → token no Pagar.me → pedido → webhook → fatura `pago`
  (`order.paid` aplicou; `charge.paid` chegou depois e foi tratado como `ja_pago`, idempotente).
- **Exigências do Pagar.me descobertas**: telefone do cliente (`phones.mobile_phone`) e endereço de cobrança em
  `payments[].credit_card.card.billing_address` (o token não leva endereço). Por isso o formulário pede celular, CEP
  (autopreenche pelo ViaCEP), número, rua, bairro, cidade e UF.
- **Webhook do Pagar.me chega SEM `X-Hub-Signature`** nesta conta (só headers de infraestrutura): a validação por HMAC
  recusava tudo em silêncio. Agora o corpo é só um aviso: o receptor consulta o pedido/cobrança na API do Pagar.me com a
  chave secreta, confere o status real contra o tipo do evento e monta o evento só com dados da API (id determinístico
  `tipo:id`). Corpo forjado, id inexistente, status diferente ou API fora do ar → 401 e registro `WEBHOOK_RECUSADO` em
  `saas_audit_logs` (só nomes de headers, formato da assinatura, tipo e tamanho; nunca valores nem corpo).
- O webhook precisa existir no ambiente **Teste** do Pagar.me (conta "Tauze Class - test"; o seletor Produção/Teste fica
  no menu da conta, no topo esquerdo do painel). Em produção, criar o webhook equivalente no ambiente Produção.
- Mensagens de recusa em português (`mensagemDeRecusa`); o motivo bruto do gateway vai só para o log e para
  `saas_invoices.notes`.
- **Assinatura recorrente validada no sandbox (09/12/2026)**: o `POST /subscriptions` precisou de (a) `card.billing_address`
  (mesmo endereço do pedido avulso) e (b) `billing_type: 'exact_day'`, pois o Pagar.me recusa `billing_day` com `prepaid`
  ("The billing_day field is required only if the billing_type is equal to 'exact_day'"). A primeira cobrança é feita na
  hora e a próxima cai no `billing_day` (≤ 28) do mês seguinte. A fatura virou `pago`, `tenants.gateway_ids.assinatura`
  guardou a assinatura e `valid_until` avançou 1 mês.
- **Corrida entre `invoice.paid` e `charge.paid`** (mesmo pagamento da assinatura, chegam juntos): os dois aplicavam o
  pagamento em paralelo (duas auditorias `INVOICE_PAID`) e, se um chegasse depois, criariam "renovação" duplicada.
  Migration `20261219120000_webhook_pagamento_unico_por_evento.sql` (aplicada): trava por todos os ids do evento e pela
  assinatura, grava os ids do evento na fatura (o seguinte vira `ja_pago`) e só aceita renovação se a assinatura não teve
  fatura paga nos últimos 10 dias. Cenário SQL com rollback: `supabase/tests/cenario_webhook_pagarme_assinatura_pct01.sql`.
- Erros do Pagar.me agora gravam a mensagem **e** o corpo/campos recusados (só em log e `saas_invoices.notes`).
- **Troca de plano pelo cartão validada no sandbox**: fatura `troca_plano` paga no formulário → plano novo aplicado só
  após o webhook, `plano_pendente` zerado, nova assinatura guardada, validade +1 mês, **assinatura anterior cancelada no
  Pagar.me** pelo próprio sistema, e o 2º evento do mesmo pagamento virou `ja_pago` (uma só auditoria).
- Bug achado nessa validação: o `subscription.canceled` da assinatura ANTIGA marcava o tenant com `assinatura_cancelada_em`.
  Migration `20261219130000_cancelamento_assinatura_antiga.sql` (aplicada): só conta o cancelamento da assinatura vigente.
  Cenário: `supabase/tests/cenario_cancelamento_assinatura_antiga_pct01.sql`.
- **Republicar após qualquer mudança em `_shared/`**: as 4 funções (`saas-pay-invoice`, `saas-change-plan`,
  `saas-create-checkout`, `saas-webhook-receiver`) empacotam a pasta `_shared`. Em 09/12 a `saas-change-plan` e a
  `saas-create-checkout` ainda estavam na v38 (12:54 UTC), sem as correções do cartão.
- **Botão "Plano & Upgrade" validado de ponta a ponta (sandbox, 09/12)**: tela → forma de pagamento → formulário do cartão no
  próprio modal (R$ 197) → webhook → plano Cria aplicado, assinatura guardada, 2º evento `ja_pago`. Texto da opção de
  cartão corrigido (não fala mais em "página do banco emissor").
- Pendências do dono no Pagar.me (pedem a senha de login da conta): assinaturas de teste `sub_MDKyXj9cATVjY2gA` e `sub_DJz5jyWHOMFGm7GZ` (conta de
  Teste) e o link de teste de R$ 10 em Produção (`pl_bQKdY…`).
- Dados de teste removidos (faturas `TESTE PCT-01*`, eventos de teste; `document` e `gateway_ids` do tenant Elite Agro
  voltaram ao vazio).
