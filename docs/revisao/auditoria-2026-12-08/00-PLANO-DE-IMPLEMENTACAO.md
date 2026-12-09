# Tauze ERP — Plano de implementação da auditoria de 08–09/12/2026

Plano para ser executado **pacote a pacote por sessões do Claude Sonnet**, gastando o mínimo de tokens.
O detalhe de cada correção (arquivo:linha, SQL, regra, critério de aceite) já está escrito nos relatórios
desta pasta. Este arquivo diz **o que fazer, em que ordem, juntando o quê, e com quais cuidados**.

| Arquivo | Conteúdo | Nota de prontidão |
|---|---|---|
| `01-rebanho-lotes-pastos-pesagem.md` | Animais, lotes, pastos, pesagem (REB-xx) | 5,5/10 |
| `02-sanidade-reproducao-protocolos.md` | Sanidade (SAN-xx), reprodução e IATF (REP-xx) | 5,5/10 |
| `03-nutricao-confinamento-compra-venda-gado.md` | NUT, CONF, CPA (compra de gado), ROM (romaneio), PNL (painel) | 5,5/10 |
| `04-estoque-compras.md` | Estoque (EST-xx), Compras e cotação (COM-xx) | 6,5 / 5,5 |
| `05-vendas-financeiro-relatorios.md` | VEN, FIN, REL | 5 / 6 / 3 |
| `06-frota-mercado.md` | FRO, MER | 6 / 4 |
| `07-admin-saas-onboarding.md` | SAAS, ADM, UX | **3/10 comercial** |
| `08-integracoes-entre-modulos.md` | INT-xx (cadeias de ponta a ponta) | custo/@ 3/10, margem do lote 2/10 |
| `09-teste-ao-vivo-ciclo-completo.md` | VIVO-xx (compra → chegada → pesagem → vacina → trato → abate → acerto) | — |
| `00-indice-achados.md` | Uma linha por achado: severidade, ID, esforço, linha no relatório | — |

**Total:** 373 achados — 24 P0, 128 P1, 188 P2, 33 P3. Todo P0 e P1 tem pacote (o índice é gerado por
`node gerar-indice.cjs .` nesta pasta; rode de novo se um relatório mudar).

## Veredito em uma frase

O **curral funciona** (compra, chegada, pesagem, vacina, trato, embarque e acerto são atômicos e foram
validados ao vivo com dinheiro e estoque batendo), mas o sistema **ainda não pode ser vendido**: a cobrança
do SaaS não reconhece pagamento e aceita webhook forjado, várias permissões só existem na tela, e o número
que o pecuarista mais quer — **custo da arroba produzida e margem do lote** — não existe em lugar nenhum
(no teste, o lote deu R$ 3.035,83 de margem e nenhuma tela mostra isso).

---

## 1. Regras para toda sessão Sonnet (ler antes de qualquer pacote)

1. **Ler só o necessário.** Abra este plano, ache o pacote, e para cada ID leia **só a seção do achado** no
   relatório (o índice dá a linha; use `Read` com `offset`/`limit` ≈ 30 linhas). Não leia relatórios inteiros.
2. **O banco vivo manda, não o repositório.** Várias funções têm corpo no banco diferente da última migration
   (lista em `08-…md`, seção 5: `apply_nutrition_feed`, `conclude_romaneio`, `registrar_acerto_romaneio`,
   `rpc_registrar_compra_animais`, `rpc_baixar_animal`, `register_health_event`, `estornar_movimentacao`,
   `get_dashboard_custeio`, `check_periodo_aberto_fn` e outras). Antes de alterar uma função, pegue a definição viva:
   `npx supabase db query --linked "select pg_get_functiondef('public.NOME'::regproc)"` (rodar em `C:\Saas`) e
   escreva a migration **a partir dela**.
3. **Migrations:** arquivo novo em `supabase/migrations/AAAAMMDDHHMMSS_descricao.sql`, idempotente
   (`CREATE OR REPLACE`, `IF NOT EXISTS`, `DROP CONSTRAINT IF EXISTS`). **Nunca** `supabase db push` (histórico
   dessincronizado). O agente pode ensaiar com `BEGIN; … ROLLBACK;`; se o ensaio for bloqueado, entregar o
   arquivo e o comando para o dono rodar no terminal dele:
   `npx supabase db query --linked -f supabase/migrations/<arquivo>.sql`. Não seguir para a validação ao vivo
   antes de a migration estar aplicada.
4. **Commits:** `C:\Saas` é compartilhado por várias sessões e o pre-commit (lint-staged) já reverteu a árvore.
   Commitar em **worktree isolado** (procedimento na memória `saas-commit-isolado-lint-staged-perigo`): copiar só
   os arquivos do pacote, commit com o hook rodando (nunca `--no-verify`), `git update-ref` só se a `main` não
   andou. Um commit por pacote. **Sem push** sem ordem explícita do dono.
5. **Checagens antes de dar o pacote por pronto:**
   `node node_modules/typescript/bin/tsc -p tsconfig.app.json --noEmit` · `npx eslint <arquivos do pacote>` ·
   `npx vitest run <testes do módulo>` (a suíte completa estava verde em 08/12, b7a7d8e). Toda regra de cálculo
   nova ganha teste unitário em `src/utils/*.test.ts` (fórmula com números do critério de aceite).
6. **Validação ao vivo:** dev server `npm run dev` (porta 5173) e Browser pane; tenant de teste **Elite Agro**
   (`95f3aceb-…`) ou **QA COMPRAS** (`ad7620c4-…`, com usuários de perfil limitado). Todo dado criado leva o
   prefixo `ZZ<pacote>` (ex.: `ZZ12 Lote`). Conferir na tela **e** por SELECT. Os dados `ZZA8` do teste ao vivo
   (ver `09-…md`) servem de base para validar custo e resultado do lote.
7. **Interface:** português do Brasil, linguagem do pecuarista, sem jargão técnico, sem caixa alta gritando,
   sem "guia de passos" com cara de manual. Mensagem de erro diz o que fazer. Olhar a captura antes de concluir.
8. **Não inventar regra legal/fiscal.** Alíquota, base de Funrural, calendário oficial, PNIB, LCDPR: tornar
   configurável e marcar "confirmar com o contador/veterinário". Ver decisões D-xx abaixo.
9. **Escopo fechado.** Fazer só os IDs do pacote. Achou outro problema? Anotar no fim do relatório do pacote,
   não corrigir junto.
10. **Ao terminar**, acrescentar no fim deste arquivo, em "Registro de execução", uma linha:
    `PCT-xx | data | commit | migrations (aplicada? s/n) | IDs feitos | IDs adiados e por quê`.

### Modelo de prompt para abrir cada sessão

```
Implemente o pacote PCT-XX de C:\Saas\docs\revisao\auditoria-2026-12-08\00-PLANO-DE-IMPLEMENTACAO.md.
Siga a seção 1 (regras) do plano. Leia apenas as seções dos achados listados no pacote, usando as linhas
do 00-indice-achados.md. Comece pela definição viva no banco de cada função que for alterar.
Entregue: código + testes + migration (se houver) + validação ao vivo com dados ZZXX + commit isolado
+ linha no "Registro de execução". Se uma decisão D-xx do pacote estiver em aberto, pare e pergunte.
```

---

## 2. Decisões do dono — TODAS RESPONDIDAS em 09/12/2026

Nenhum pacote está mais bloqueado por decisão. Ao implementar, seguir exatamente o texto da coluna "Decidido".

| ID | Tema | Decidido (09/12/2026) | Como implementar | Pacotes |
|---|---|---|---|---|
| D-01 | Gateway da assinatura | **Revisto pelo dono em 09/12 na sessão do PCT-01:** cartão pago **dentro do site** (formulário no modal, tokenizado no navegador direto no Pagar.me; só o token chega ao servidor); Pix e boleto no Asaas; **sem gateway reserva** e nada redireciona para fora. O texto original abaixo vale só no que não conflita. Original: **Asaas e Pagar.me, combinados**: roteamento por forma de pagamento **e** gateway reserva | Tabela de configuração no painel do dono: para cada forma (Pix, boleto, cartão recorrente) escolher gateway principal e reserva. Padrão inicial: Pix e boleto → Asaas (reserva Pagar.me); cartão → Pagar.me (reserva Asaas). Sempre checkout/tokenização hospedados (cartão nunca passa pelo servidor). Cada assinatura guarda o gateway em que nasceu; a reserva só vale para cobranças novas. Webhook de cada gateway com assinatura validada. Pagar.me: dia de cobrança nunca acima de 28. Stripe sai do fluxo (não apagar código agora; desligar na tela) | PCT-01, PCT-02 |
| D-02 | Inadimplência | Aviso no vencimento → **7 dias: somente leitura** → **30 dias: bloqueio**, exportação dos dados sempre liberada; dados guardados 90 dias após o bloqueio | Job diário (pg_cron ou função agendada) que move `tenants.status`; RLS de escrita respeita "somente leitura"; pagamento confirmado reativa na hora | PCT-02 |
| D-03 | Cotações (MER-01) | **Licença será contratada em breve; manter a coleta automática** | Não remover a coleta. Isolar a fonte atrás de uma interface (`fonte_cotacao`), para trocar pela licenciada sem mexer nas telas; mostrar "Fonte: CEPEA/ESALQ" e data em todo número. Registrar no fim deste plano quando a licença for contratada | PCT-29 |
| D-04 | Funrural/Senar | **Configurável com padrão provisório** até o contador responder | Em Configuração fiscal: alíquotas, base do acerto (padrão "bruto + bonificações − descontos"), retenção na compra de PF **desligada por padrão**; texto "confirmar com o contador" ao lado | PCT-18, PCT-25, PCT-27 |
| D-05 | Venda de animal vivo em carência | **Avisar e registrar**; abate sempre bloqueado | Romaneio de Venda aceita animal em carência após confirmação; grava a lista e a data de liberação no romaneio e no PDF ("em carência até dd/mm") | PCT-18 |
| D-06 | Custo de animal morto | **Os dois números sempre calculados; padrão "com perdas"**, configurável por fazenda | `resultado_lote()` devolve `custo_arroba_produzida_com_perdas` e `…_sem_perdas` e a linha "Perdas por morte"; Admin › Bovinocultura escolhe o número principal (padrão com perdas); no DRE a mortalidade aparece em linha própria. Bezerro nascido: custo zero até a desmama | PCT-14, PCT-15, PCT-16 |
| D-07 | Rateio de despesas indiretas | **Configurável, padrão cabeça-dia** (opção UA-dia) | Parâmetro em `fazendas.configuracoes.pecuaria` lido por `useParametrosPecuaria()`/`fn_pecuaria_parametro` | PCT-16 |
| D-08 | Calendário sanitário | **Vazio + 3 modelos sugeridos** (cria, recria, engorda) que o veterinário revisa e ativa | Modelos marcados "sugestão — revisar com o veterinário"; nada obrigatório no código | PCT-21 |
| D-09 | Planos e limites | **Manter a tabela atual** (Cria R$ 197 · 2 usuários/500 animais/1 fazenda; Recria R$ 397 · 5/2.000/3; Engorda R$ 697 · 15/10.000/10; Arroba R$ 1.297 · 50/50.000/50; trial 14 dias). **Ao passar do limite: bloqueia só o novo cadastro**; o que existe continua funcionando | Gatilhos no banco para animais (já existe para animais — conferir), usuários e fazendas lendo `saas_plans`; aviso a partir de 90% do limite (inclusive em compra de gado e nascimento); mensagem com convite a subir de plano; tela de uso × limite em Assinatura | PCT-02, PCT-30 |
| D-10 | Custo de lançamento que baixa estoque | **Custo médio do produto NA DATA do manejo/trato**, não o do dia em que foi digitado (decidido pelo dono em 09/12/2026, na sessão do PCT-10). Já vale para Sanidade (PCT-10: commits `5ac8046`, `cdf93b1`; PCT-09: `cf2a0c6`, `ac7cb9f`) | Usar `fn_custo_medio_em_info(tenant, produto, deposito, data)` (migration `20261220230000`), que devolve `(custo_medio, tem_historico)`; sem histórico até a data, manter o custo atual (nunca zero). A saída nasce com o custo atual (`fn_movimentacao_prepara`): para gravar o da data, `set_config('tauze.manter_custo','1',true)` antes do INSERT com `custo_unitario` explícito e `set_config('tauze.manter_custo','',true)` depois. Conferir gatilhos que sobrescrevem custo no INSERT (em Sanidade era `trg_auto_custo_sanidade_animais`; corrigido gravando por UPDATE logo após). Editar a data recalcula custo e a saída de estoque (modelo: `trg_sanidade_data_move_filhos`, migrations `20261220200000`/`230000`). Data que deixaria o saldo negativo é recusada (`SALDO_RETROATIVO`), com a mensagem via `traduzErroEstoque`. Modelos: `supabase/tests/cenario_pct10_custo_pela_data.sql` e `20261220240000_sanidade_custo_pela_data_do_manejo.sql`. `recalcular_sanidade_animais_batch` foi removida (sobrescrevia o custo histórico pelo atual): rotina equivalente em outro módulo deve ser avaliada para remoção | PCT-23 (Nutrição), PCT-14, PCT-24 |

---

## 3. Pacotes, em ordem de execução

Legenda: **Tam.** P (até meio dia), M (1–2 dias), G (3+ dias) · **Mig.** precisa de migration ·
**Rev.** pedir `/code-review` (de preferência com modelo maior) antes do commit, por ser dinheiro ou segurança.

### Onda 1 — Não dá para vender sem isto (segurança, cobrança, permissões)

| Pacote | IDs | Objetivo | Tam. | Mig. | Depende | Rev. |
|---|---|---|---|---|---|---|
| **PCT-01** Cobrança confiável | SAAS-01, SAAS-02, SAAS-03, SAAS-04, SAAS-07 | Plano só muda após pagamento confirmado; webhook com assinatura validada, idempotente (`saas_webhook_events`), colunas reais; checkout hospedado; "Pagar agora" funcionando. Conferido em 09/12: `saas-payment-webhook` (o sem assinatura, SAAS-03) **não está publicada** — apagar a pasta e nunca publicar; a publicada é `saas-webhook-receiver` (SAAS-02) | G | sim | D-01 | sim |
| **PCT-02** Ciclo da assinatura | SAAS-05, SAAS-06, SAAS-09, SAAS-08, SAAS-10, SAAS-14, SAAS-17 | Trial que expira de verdade, motor de inadimplência (job diário), upgrade/downgrade com pro rata e checagem de uso, add-ons, cancelamento com exportação, cupom aplicado na cobrança | G | sim | PCT-01, D-02, D-09 | sim |
| **PCT-03** Painel do dono e suporte | SAAS-11, SAAS-12 | Painel do SaaS só para super admin (checado no servidor); acesso do suporte com motivo, prazo, aviso ao cliente e trilha | P | sim | — | sim |
| **PCT-04** Permissão no servidor (módulo × ação) | REB-03, SAN-03, VEN-02, FIN-13, EST-12, COM-11, FIN-07 | Toda RPC e toda tabela sensível checam `fn_pode_modulo(modulo, acao)`; Sanidade e Reprodução com permissões próprias; leitura de financeiro só com `financeiro:read`; alçada do pagar no servidor | M | sim | — | sim |
| **PCT-05** Fazendas permitidas e visão global | ADM-01, UX-01 | Usuário restrito a fazendas vê e grava só nelas (RLS + RPC); "Visão global" não quebra listas de não-admin | M | sim | PCT-04 | sim |
| **PCT-06** Alçadas de aprovação reais | ADM-02, COM-01, COM-02 | Regra de alçada decidida e imposta no servidor; quem lança não aprova; sem atalhos | M | sim | PCT-04 | sim |
| **PCT-07** Conta e acesso | SAAS-13, ADM-03, ADM-04, ADM-05, ADM-07 | MFA com alternativa e recuperação; política de segurança aplicada; "Meu perfil" real; segundo administrador, reenvio de convite, e-mail em mais de uma organização; validade real do certificado | M | sim | — | — |

### Onda 2 — Número errado gravado ou exibido (correções rápidas, alto impacto)

| Pacote | IDs | Objetivo | Tam. | Mig. | Depende |
|---|---|---|---|---|---|
| **PCT-08** Financeiro urgente | FIN-01, FIN-02, INT-03 (= FIN-05), INT-05, COM-08, FIN-03 (= ADM-06), INT-12 | Adiantamento volta a gravar; fluxo de caixa com todos os títulos e saldo certo; compensação não reescreve o valor do título; apagar título devolve o adiantamento; fechamento de período pela data do fato e valendo em **todos** os módulos de origem | M | sim | — |
| **PCT-09** Estoque urgente | EST-02, EST-03, EST-05, INT-19 (= EST-04) | Transferência leva lote e validade; saída não passa do saldo do lote; entrada sem custo exige confirmação; estorno de saída que pertence a outro documento só pelo documento | M | sim | — |
| **PCT-10** Sanidade e reprodução urgente | SAN-01, SAN-02, REP-01, REP-10, VIVO-04 | Editar manejo troca produto, estoque e custo juntos; confirmar agendado usa a dose certa; indicadores da estação sem corte de 1.000 linhas e por estação; RPC sem migration ganha migration; editar data move aplicação e reforço | M | sim | — |
| **PCT-11** Frota: custo e consumo | FRO-01, FRO-02, FRO-04 | Custo/hora e km no mesmo período do uso; uma só fórmula de consumo (km/l, l/h) com alerta; frete de venda não cobrado do lote que ficou | M | sim | — |
| **PCT-12** Indicadores corrigidos | INT-06 (= parte de REL-03), VIVO-01, NUT-03, REL-01 | Painel executivo lendo rebanho ativo, recebido e resultado certos; conversão alimentar só com base válida e sem sal mineral; cada cartão de relatório abre o que promete (ou sai do catálogo) | M | não | — |
| **PCT-13** Rebanho: defeitos pequenos | REB-06, REB-07, REB-08, REB-09, REB-17, ROM-02, ROM-03, NUT-01 | Brinco reutilizável após saída; bastão RFID procura pelo eletrônico; quarentena manual tem saída; sem pesagem/manejo em animal baixado; remanejo entre fazendas troca pasto e exige GTA; transferência sem destino não vira abate; lista de embarque paginada; lote em quarentena recebe trato | M | sim | — |

### Onda 3 — Custo e resultado (o coração do produto para o pecuarista)

| Pacote | IDs | Objetivo | Tam. | Mig. | Depende | Rev. |
|---|---|---|---|---|---|---|
| **PCT-14** Motor único de custo do animal | INT-02 (spec completa no relatório 08), REB-01, FIN-10 (parte), EST-01, INT-01 (= ROM-01), INT-04 | `vw_custo_animal_lancamentos` + `custo_animais_resumo()`; todas as telas (painel, dossiê, margem do romaneio, Financeiro, confinamento) leem dela; custo do morto absorvido pelo lote; remover `vw_custeio_cabeca_diario` | G | sim | PCT-08, PCT-09, D-06 | sim |
| **PCT-15** Resultado e fechamento do lote | INT-07, INT-08 (= PNL-01), VIVO-03, VIVO-10, REB-18, CONF-01, CONF-02, CONF-03 | `resultado_lote()` com custo da @ produzida, custo cabeça-dia e margem; títulos automáticos com lote, emissão, documento, parcelamento e terceiro; "Encerrar lote" quando zera; fechamento do confinamento calculado no servidor | G | sim | PCT-14 | sim |
| **PCT-16** Competência, DRE e despesas no custo | INT-09, INT-14, REL-02, FIN-08 (= COM-07), INT-13, FRO-05, INT-10 (= FRO-06) | Compra de gado e insumo vira estoque/ativo e só vira custo no consumo/venda; DRE por competência com custo do gado vendido; despesas indiretas rateadas por cabeça-dia; frete sem dupla contagem; posto pago à vista chega ao Financeiro | G | sim | PCT-14, D-07 | sim |
| **PCT-17** Estornos e baixas parciais | INT-11 (= ROM-05), FIN-09, FRO-07, FIN-04, FIN-06 | Estornar venda concluída (animais voltam, título cancelado); título de origem protegido no Financeiro; baixa parcial; conciliação também com títulos já baixados e movimentos avulsos | G | sim | PCT-15 | sim |

> PCT-12 vem antes da Onda 3 porque corrige leituras **independentes** do motor de custo. Os indicadores de
> custo do painel só ficam certos depois de PCT-14/15.

### Onda 4 — Regras zootécnicas do rebanho

| Pacote | IDs | Objetivo | Tam. | Mig. | Depende |
|---|---|---|---|---|---|
| **PCT-18** Compra e venda de gado | CPA-01, CPA-02, ROM-04, VIVO-02, VIVO-07, VIVO-08, VIVO-09, VIVO-11 | Funrural na compra de PF; acerto da compra pelo peso de chegada e morte por conta do vendedor; acerto de abate por animal (carcaça, classificação, preço por categoria); alerta de quebra fora da faixa; venda viva em carência configurável; base do Funrural explícita | G | sim | PCT-15, D-04, D-05 |
| **PCT-19** Lote, pasto e lotação | REB-02, REB-13, REB-19, REB-16 | Lotação em UA/ha pelo pasto real de cada animal; movimentação de pasto numa RPC; ocupação/descanso medidos com altura de entrada e saída; manejo de pastagem com produto, dose, área, custo e baixa | G | sim | PCT-13 |
| **PCT-20** Ciclo de vida do animal | REB-04, REB-05, REB-10, REB-11, REB-12, REB-14, REB-15 | Movimentação sempre com histórico; data de entrada e pesagem retroativa; castração; categoria por idade (era), sexo, castração e partos; baixa completa (peso, valor, causa, estorno); uma só fórmula de GMD com intervalo mínimo; evolução de rebanho (saldo inicial + nasc. + compras − mortes − vendas = saldo final) com fechamento | G | sim | PCT-14 |

### Onda 5 — Sanidade, reprodução e nutrição

| Pacote | IDs | Objetivo | Tam. | Mig. | Depende |
|---|---|---|---|---|---|
| **PCT-21** Sanidade | SAN-04, SAN-05, SAN-06, SAN-07, SAN-08, VIVO-05 | Etapa de protocolo exige produto (carência, estoque e custo); natureza do manejo preservada; calendário por categoria/idade com quem está atrasado; lote do frasco escolhido do estoque (validade herdada); caso clínico com diagnóstico, desfecho, morbidade e mortalidade por lote | G | sim | PCT-10, D-08 |
| **PCT-22** Reprodução | REP-02, REP-03, REP-04, REP-05, REP-06, REP-07 | Estação de monta com matrizes expostas, lotes e touros; diagnóstico com idade gestacional e método; ressincronização condicionada ao diagnóstico; desmama (peso ajustado 205 d); indicadores da cria com denominador "vaca exposta"; gemelar, raça do pai, peso ao nascer | G | sim | PCT-10 Follow-up (09/12): migrations 20261220180000 (versiona 10 funções órfãs + 4 gatilhos), 20261220180500 (remove rpc_execute_protocol_step), 20261220210000 (remove 6 funções sem uso), 20261220220000 (remove recalcular_sanidade_animais_batch), 20261220240000 (**custo do manejo pelo custo médio da data do manejo**, usa fn_custo_medio_em_info do PCT-09; lançamento/confirmação retroativos gravam custo da data, saída mantém o custo via tauze.manter_custo; edição de data recalcula — gatilho do PCT-09, migrations 20261220200000/230000); todas aplicadas. Data que deixaria estoque negativo é recusada (SALDO_RETROATIVO) em lançar, confirmar e editar a data, com mensagem em português na tela. Validado ao vivo: manejo agendado de 25/11 confirmado = R$ 5,00/ml (R$ 30,00) contra custo atual ≈ 6,50; data 10/11 recusada. |
| **PCT-23** Nutrição | NUT-02, VIVO-06, **D-10 no trato** | Leitura de cocho, sobra, previsto × fornecido, trato por horário; salvar dieta sem linha vazia; **custo do trato pelo custo médio na data do trato** em `apply_nutrition_feed` (e em `custos_animal`/`nutricao_animais`), editar a data do trato recalcula custo e saída de estoque, e remover rotina que sobrescreva custo histórico pelo atual — tudo conforme D-10 | G | sim | PCT-12, PCT-10 na `main` |

### Onda 6 — Estoque e compras

| Pacote | IDs | Objetivo | Tam. | Mig. | Depende |
|---|---|---|---|---|---|
| **PCT-24** Estoque | EST-06, EST-07, EST-08, EST-09, EST-10, EST-11 | "Controla lote" no cadastro; centro de custo/máquina/talhão gravados na saída e responsável real; filtros que filtram; tela de lotes e vencimentos; inventário com aprovação e motivo; reposição até o máximo e saldo certo | G | sim | PCT-09 |
| **PCT-25** Compras | COM-03, COM-05, COM-06, COM-16, COM-17, COM-18 | Cotação com todos os itens da solicitação; nota conferida contra o pedido (preço, quantidade, item fora do pedido); IPI/ICMS-ST/seguro no custo; XML converte unidade do fornecedor (saco → kg), lê lote/validade e recusa CNPJ de outro destinatário; retenções da nota de serviço geram títulos a recolher; Funrural só quando cabe e com alíquota configurável | G | sim | PCT-06, D-04 |

### Onda 7 — Vendas, financeiro e relatórios

| Pacote | IDs | Objetivo | Tam. | Mig. | Depende |
|---|---|---|---|---|---|
| **PCT-26** Contrato e pedido de gado | VEN-01, VEN-03, VEN-04, MER-04 | Contrato a termo com volume, preço fixo/a fixar, janela e entregas vindas do romaneio; pedido só "entregue" com romaneio/nota; hedge na B3 separado de contrato de venda (vencimento, margem, ajuste) | G | sim | PCT-17 |
| **PCT-27** Crédito rural e LCDPR | FIN-11, FIN-12 | Crédito com carência, periodicidade, garantias, edição e cancelamento; LCDPR acompanhando estorno, com nº do documento e validação do arquivo | M | sim | PCT-16, D-04 |

### Onda 8 — Frota e mercado

| Pacote | IDs | Objetivo | Tam. | Mig. | Depende |
|---|---|---|---|---|---|
| **PCT-28** Frota | FRO-03, FRO-08, FRO-09, FRO-10 | Depreciação por bem (vida útil, residual, fim); fechamento da bomba com sequência e saldo físico; fila offline que não perde registro (e abastecimento na fila); apontamento fechando com horímetro e custo | M | sim | PCT-11 |
| **PCT-29** Mercado | MER-01, MER-02, MER-03, MER-05, MER-06, MER-07 | Fonte licenciada ou dado do cliente; praça/base regional; ponto de equilíbrio por lote com custo real (usa PCT-15); coleta que falha avisa no dia; lacunas visíveis; "motor histórico" sem coluna inexistente | M | sim | D-03, PCT-15 |

### Onda 9 — Produto SaaS e primeiro dia

| Pacote | IDs | Objetivo | Tam. | Mig. | Depende |
|---|---|---|---|---|---|
| **PCT-30** Implantação guiada | SAAS-15, UX-02, UX-03 + tabela "Promessa × entrega" do relatório 07 | Assistente do primeiro dia (fazenda, pastos, lotes, planilha de animais, saldos iniciais de estoque e banco); telas pagas não somem do menu; "funciona offline" só onde é verdade (ou ampliar a fila); landing sem promessa que o sistema não cumpre | G | parcial | PCT-02 |

### Onda 10 — Melhorias P2 e acabamento P3

Um pacote por relatório, na ordem do índice (P2 antes de P3), **depois** que o pacote principal do mesmo
módulo estiver feito: **PCT-31** (01), **PCT-32** (02), **PCT-33** (03), **PCT-34** (04), **PCT-35** (05),
**PCT-36** (06), **PCT-37** (07), **PCT-38** (08). Dividir em sessões de no máximo ~8 achados.
Pular os P2/P3 que um pacote anterior já resolveu (o índice marca duplicatas na coluna "ver").

---

## 4. Mapa de conflito de arquivos (não rodar em paralelo)

Pacotes que mexem nos mesmos arquivos ou funções devem ir **um de cada vez**:

- `RomaneioEmbarqueModal.tsx`, `conclude_romaneio`, `registrar_acerto_romaneio`, `margem_romaneio`:
  PCT-13, PCT-14, PCT-15, PCT-17, PCT-18, PCT-26.
- `rpc_registrar_compra_animais`, `PurchaseForm.tsx`, `ChegadaModal.tsx`: PCT-15, PCT-18.
- `contas_pagar`/`contas_receber`, `titulos.ts`, `check_periodo_aberto_fn`: PCT-08, PCT-15, PCT-16, PCT-17, PCT-27.
- `movimentacoes_estoque`, `estornar_movimentacao`, `lib/movimentacaoEstoque.ts`: PCT-09, PCT-14, PCT-24.
- `HealthManagement.tsx`, `register_health_event`, `rpc_*_health_event`: PCT-10, PCT-21.
- `AnimalManagement.tsx`, `AnimalDetail.tsx`, `animalUtils.ts`: PCT-13, PCT-14, PCT-20.
- `usePermissions.ts`, `fn_pode_modulo`, policies RLS: PCT-04, PCT-05, PCT-06.
- `saas-*` edge functions, `TenantBilling.tsx`, `saas_invoices`: PCT-01, PCT-02.

Podem correr em paralelo com segurança (arquivos distintos): Onda 1 (PCT-01/03) × PCT-09 × PCT-11 × PCT-10.

## 5. Teste de regressão de ponta a ponta (rodar ao fim de cada onda)

Repetir o roteiro do `09-teste-ao-vivo-ciclo-completo.md` com prefixo novo (`ZZR<onda>`), e conferir:

1. Compra 10 cab. → 5 títulos com lote, emissão, documento e parcelamento (após PCT-15).
2. Chegada com 1 morte → custo redistribuído; quebra fora da faixa pede confirmação (após PCT-18).
3. Pesagem em massa 30 d depois → GMD igual em Pesagens, Lotes, Dossiê e Painel (após PCT-20).
4. Vacina no lote → 9 doses baixadas, custo R$ 3/animal, carência bloqueando abate.
5. Trato diário por 14 d → conversão alimentar plausível (5–9) ou "sem base".
6. Abate + acerto → `resultado_lote()` = receita − aquisição − trato − sanidade − rateios; o mesmo número no
   detalhe do lote, em Financeiro › Custo por lote, na margem do romaneio e no painel (após PCT-14/15).
7. Estornar o romaneio → animais voltam ATIVO, título cancelado, resultado do lote recalculado (após PCT-17).
8. Usuário de perfil só-leitura e usuário restrito a outra fazenda: nenhum dos passos acima grava (após PCT-04/05).

## 6. Estimativa

| Onda | Pacotes | Esforço aproximado (sessões Sonnet) |
|---|---|---|
| 1 Segurança/cobrança | 7 | 10–14 |
| 2 Números errados | 6 | 6–8 |
| 3 Custo e resultado | 4 | 10–14 |
| 4 Rebanho | 3 | 8–10 |
| 5 Sanidade/reprodução/nutrição | 3 | 8–10 |
| 6 Estoque/compras | 2 | 5–7 |
| 7 Vendas/financeiro | 2 | 4–6 |
| 8 Frota/mercado | 2 | 4–5 |
| 9 Primeiro dia | 1 | 3–4 |
| 10 P2/P3 | 8 | 15–20 |

**Caminho mínimo para começar a vender** (piloto pago com 3–5 fazendas): Ondas 1, 2 e 3 + PCT-30.
O resto pode entrar com clientes usando, desde que o caminho mínimo esteja validado ao vivo.

---

## Registro de execução

| Pacote | Data | Commit | Migrations (aplicada?) | IDs feitos | Adiados / motivo |
|---|---|---|---|---|---|
| PCT-08 | 09/12/2026 | 8f93453 | 20261218090000, 100000, 110000, 120000 (aplicadas via `db query`, s) | FIN-01, FIN-02, INT-03 (= FIN-05 pelo valor_original), INT-05, COM-08, FIN-03 (= ADM-06 só o núcleo: regra de período), INT-12 | ADM-06: reabertura com motivo/auditoria e resumo antes de fechar; FIN-05: tabela titulos_baixas (depende de FIN-04); INT-12 item 4 (aviso na tela do rebanho). Validado ao vivo: tela do Fluxo de Caixa (Elite Agro) confere com SELECT (7 lançamentos, 4 atrasados) e cenário SQL com 25 verificações OK |
| PCT-08b (ADM-06 resto + INT-12 item 4) | 09/12/2026 | ver git log (commit "feat(admin): fechamento contabil com motivo") | 20261218170000 (aplicada via `db query`, s) | ADM-06: colunas reaberto_*, auditoria, RPCs periodo_contabil_fechar/reabrir/resumo, tela com motivo (10+ car.) e resumo de pendencias antes de fechar; INT-12 item 4: aviso de divergencia rebanho x contabil; traducao PERIOD_CLOSED/AUTO_LOCKED/PERIODO_FECHADO no tradutor global (erroGlobal.ts) | Nada adiado. Obs.: o resumo usa extrato_linhas PENDENTE como "movimento nao conciliado" |
| FIN-04/05 (fora de pacote; pedido avulso) | 09/12/2026 | ver git log (feat(financeiro): baixa parcial) | 20261218140000 (aplicada via `db query`, s) | FIN-04, FIN-05 (livro `titulos_baixas`, `valor_pago`, baixa parcial, estorno por baixa, compensação como linha). **Divergência do texto do FIN-05:** desenho híbrido — `valor_total` segue = saldo enquanto o título está pendente (e volta ao valor cheio ao quitar); `valor_original` = cheio; invariante pendente: `valor_original = valor_total + valor_pago`. Escolhido por haver ~10 funções SQL e ~25 arquivos lendo `valor_total` como saldo | LCDPR lê o dinheiro de baixa parcial só na quitação (data da última baixa); conciliação de extrato continua baixando o saldo inteiro (FIN-06); resumo do mês ainda não soma baixas parciais de título aberto. Validado ao vivo (Elite Agro, ZZ04F): 4.000 → saldo 6.000; +6.000 → pago; cenário SQL `cenario_baixa_parcial_fin04_fin05.sql` com 22 verificações OK (inclui 2 estornos e 4 movimentos) |
| PCT-01 | 09/12/2026 | ver git log (branch `feat/pct01-cobranca`, "feat(cobranca): PCT-01") | 20261219100000 (aplicada via `db query` em 09/12/2026, s; cenário SQL com 18 verificações OK no banco vivo) e 20261219110000 (baixa manual + conciliação; **pendente** de aplicar — ensaiada com rollback, 5 verificações OK) | SAAS-01 (plano só muda após pagamento; fatura primeiro; plano não público recusado), SAAS-02 (`fn_saas_processar_evento` + `saas_webhook_events`, idempotente, colunas reais), SAAS-03 (pasta `saas-payment-webhook` apagada; Asaas por token e Pagar.me por HMAC no `saas-webhook-receiver`), SAAS-04 (cartão só em página hospedada; `saas-process-payment` apagada), SAAS-07 (`saas-pay-invoice`), D-01 (roteamento por forma + reserva no painel, Stripe fora da tela, Pagar.me dia ≤ 28) | Cartão dentro do site (Pagar.me) e Pix/boleto (Asaas) validados no sandbox em 09/12; webhook do Pagar.me (sem assinatura) confirmado na API; falta validar assinatura recorrente/troca de plano pelo cartão e desativar o link de produção antigo do Pagar.me — ver `PCT-01-cobranca-notas.md` |
| PCT-11 | 09/12/2026 | ver git log (branch `feat/pct11-frota-custo-consumo`, "feat(frota): PCT-11") | 20261220100000 (visão do custo por trecho medido), 20261220110000 (faixas de alerta por máquina), 20261220120000 (frete de venda fora do lote + CPV) (aplicadas pelo dono via `db query` em 09/12/2026, s; custo ensaiado com rollback: combustível 7.200, uso 200, R$ 36,00/h, e 2 leituras → NULL `POUCAS_LEITURAS`; janela fixa de 365 dias corrigida depois da 1ª validação); 20261220130000 (limpa lote de apontamentos antigos de frete de venda; 0 linhas no banco vivo; o dono aplica) | FRO-01 (custo no mesmo período do uso, 3+ leituras/30 dias/uso mínimo, motivo sem custo, dica com o período; script `supabase/scripts/recalcular_custo_apontamentos.sql` com simulação), FRO-02 (`utils/consumo.ts`: tanque cheio a tanque cheio, L/h e km/L, média ponderada, meta ou mediana, faixas por máquina; usado na tabela, aba Análise, filtro, exportação, painel e relatório de consumo por responsável; 19 testes), FRO-04 (apontamento do frete de VENDA sem lote; `despesa_frete_venda` soma o caminhão próprio) | Validado ao vivo (Elite Agro, ZZ11): caminhão 2,20 km/L = "Consumo alto" na tabela, aba Análise, filtro e painel; custo R$ 7,90/km (combustível 3.300 sobre 1.500 km, 1º abastecimento fora); frete de venda R$ 2.370 com apontamento sem lote, maquinário do lote inalterado e despesa de venda +R$ 2.370. Exportação só por código/tsc. Depreciação do trecho segue por dia (provisório) até o PCT-28/FRO-03. `FuelForm` (aviso de consumo ao digitar) ainda tem conta própria |
| PCT-10 | 09/12/2026 | ver git log (branch `feat/pct10-sanidade-reproducao`, "feat(sanidade): PCT-10") | 20261220150000 (SAN-01 + VIVO-04: gatilhos), 20261220160000 (SAN-02: `rpc_confirm_health_event`), 20261220170000 (REP-10: versiona `register_reproduction_events_batch` e `rpc_execute_protocol_step`) — as 3 aplicadas via `db query` pelo dono em 09/12/2026 (s); ensaio com rollback: 20 verificações OK (`supabase/tests/cenario_pct10_sanidade_reproducao.sql`) | SAN-01 (manejo realizado com produto/dose/alvo somente leitura + gatilho recusa troca do nome; pendente com produto trocado grava nome e carência do novo; tela envia produto_id e recusa nome sem escolher da lista), SAN-02 (confirmar exige dose, recusa frasco vencido, recalcula carência pelo cadastro, grava fase, dia de Brasília; modais de protocolo e manejo rápido exigem dose), VIVO-04 (editar a data move `sanidade_animais.data_aplicacao` e o reforço PENDENTE; reforço já realizado não é mexido e a tela avisa), REP-01 (estação: eventos em blocos de 1.000 com teto fim+150 d, toque só depois da cobertura e até a próxima cobertura; 4 testes novos), REP-10 (migration + `scripts/conferir-funcoes-orfas.cjs`) | **Decisão:** `data_manejo` NÃO foi protegido em manejo REALIZADO (VIVO-04 exige corrigir a data); data futura em realizado é recusada. Adiados: data da SAÍDA de estoque não acompanha a edição da data; órfãs de outros blocos (`check_deposito_compatibilidade`, `process_fifo_movement`, `get_esg_carbon_balance`, `get_default_tenant`, `get_my_tenant_id`, `is_admin_check`, `set_lotes_updated_at`, `update_animal_farm_from_lot`, `update_lot_and_animals_farm`, `update_user_views_modtime`); `rpc_execute_protocol_step` sem uso no app (avaliar remoção). Validado ao vivo (Elite Agro, ZZ10): SAN-01 troca A→B saiu 6 ml de B e carência 0; SAN-02 sem dose avisa e com 2 ml saiu 6 ml, fase RECRIA, bloqueio até 03/01/2027; VIVO-04 data 06/12→02/12 moveu aplicação e reforço (01/01/2027); REP-01 estação 2025 = 0 prenha/1 vazia e estação 2026 com 1.104 eventos = 2 expostas (= SQL). Limpeza: `scripts/limpar-zz10-teste.sql` (não executado) |
| PCT-09 | 09/12/2026 | ver git log (branch `feat/pct09-estoque-urgente`, "feat(estoque): PCT-09") | 20261220190000 (aplicada via `db query` em 09/12/2026, s; ensaiada antes com rollback — 2 cenários SQL, 36 verificações OK: `supabase/tests/cenario_estoque_urgente_pct09.sql` e `cenario_estoque_documentos_pct09.sql`) | EST-02 (transferência automática leva lote e validade: uma entrada por lote consumido, `movimentacoes_entrada_ids` no retorno; estorno desfaz as N entradas), EST-03 (gatilho `trg_02b_saldo_do_lote`, `SALDO_LOTE`; lote esgotado também recusa; seletor de lote com borda vermelha), EST-05 (`CUSTO_OBRIGATORIO` no servidor e na tela; preço sugerido na entrada; Doação entra pelo custo médio), INT-19/EST-04 (`fn_movimentacao_protege_documento` no lugar da guarda só de OS, `ESTORNO_PELO_DOCUMENTO`; `excluir_abastecimento`, `rpc_excluir_nota_entrada` e `cancelar_nota_saida` sinalizam `tauze.estorno_pelo_documento`; tela mostra "Desfazer em <módulo>"). Validado ao vivo (Elite Agro, ZZ09): entrada sem valor recusada na tela; transferência de 15 em Automático → destino L1 10 (07/02/2027) + L2 5 (30/06/2027), estorno zera o destino; saída de 15 no L1 (saldo 10) recusada com a mensagem e campo vermelho, 15 em Automático passa; linhas de abastecimento sem botão "Estornar" | `rpc_delete_health_event` continua gravando o estorno sem `estorno_de:` (a guarda já impede o estorno direto da saída original; mexer na função colide com o PCT-10); REFORMA_PASTO fora da guarda (não há "desfazer" na reforma); linhas de estorno ainda mostram o botão "Estornar" (o servidor recusa) |
| PCT-09b (follow-up pedido pelo PCT-10) | 09/12/2026 | ver git log ("feat(estoque): saida de estoque do manejo acompanha a data") | 20261220200000 (aplicada via `db query` em 09/12/2026, s; cenário `supabase/tests/cenario_sanidade_saida_acompanha_data_pct09.sql`, 9 verificações OK) | A saída de estoque do manejo sanitário acompanha a edição da data do manejo. O razão é imutável (UPDATE bloqueado), então o gatilho `trg_sanidade_data_move_filhos` estorna a saída na data ANTIGA e lança a nova na data NOVA com o mesmo custo (sinal `tauze.manter_custo` em `fn_movimentacao_prepara`); mês fechado (antigo ou novo) recusa com `PERIOD_CLOSED`, data sem saldo recusa com `SALDO_RETROATIVO`; o gatilho passou a ser SECURITY DEFINER (grava no razão mesmo para perfil sem acesso ao estoque); `rpc_delete_health_event` pula saída já estornada (excluir o manejo devolve uma vez só). Validado ao vivo (ZZ10 Vivo04): 06/12→04/12 deixou saída 06/12 + estorno 06/12 + saída 04/12, custo 5, saldo 491 igual | Só mexe em saída com data igual à data antiga do manejo (manejo editado antes desta migration, com data já diferente da saída, não é corrigido retroativamente) |
| PCT-09c (follow-up 2 pedido pelo PCT-10) | 09/12/2026 | ver git log ("feat(estoque): custo do manejo sanitario pelo custo medio na data") | 20261220230000 (aplicada via `db query` em 09/12/2026; cenário `supabase/tests/cenario_sanidade_custo_pela_data_pct09.sql`, 12 verificações OK) | Novas `fn_custo_medio_em(tenant, produto, deposito|NULL, data) → numeric` e `fn_custo_medio_em_info(...) → (custo_medio, tem_historico)`: replay igual ao `rebuild_kardex_fn` até o fim do dia; sem histórico devolve o custo atual com `tem_historico=false`; sem EXECUTE para anon. O gatilho `trg_sanidade_data_move_filhos` recalcula, ao mover a data de manejo REALIZADO, `sanidade_animais.valor_*`, `sanidade.custo` e o custo da saída nova pelo custo da data nova (estorno mantém o custo original; sem histórico até a nova data mantém o custo do manejo). Validado ao vivo (ZZ10 Vivo04, 2ª entrada de 500 a R$ 8 em 01/12): 04/12→03/12 deixou custo 6,50 (manejo R$ 19,50), →30/11 voltou a 5,00 (R$ 15,00) | O gatilho `trg_auto_custo_sanidade_animais` (INSERT em `sanidade_animais`) sobrescreve valor_unitario_aplicado com o custo ATUAL do saldo: lançamento/confirmação retroativa (PCT-10) precisa tratar isso. A entrada ZZ10 de teste (500 a R$ 8) ficou no banco (razão imutável) |
| PCT-04 | 09/12/2026 | ver git log (branch `feat/pct04-permissao-servidor`, "feat(seguranca): PCT-04") | 20261221100000 (SAN-03), 110000 (REB-03), 120000 (VEN-02), 130000 (FIN-07), 140000 (FIN-13/EST-12/COM-11 leitura), 150000 (COM-11 dados bancários) — todas aplicadas via `db query` em 09/12/2026 (s); 6 cenários SQL em `supabase/tests/cenario_pct04_*.sql` (13+19+11+15+58+19 verificações OK no banco vivo, com RLS real e rollback) | SAN-03, REB-03, VEN-02, FIN-13, EST-12 (permissão), COM-11 (leitura por módulo, dados bancários em tabela restrita, rota /compras/nota), FIN-07 (alçada no servidor, também no aumento de valor) | Restrição por fazenda (EST-12 itens 1 e 3, COM-11 item 4: `rpc_registrar_nota_entrada` por fazenda) → PCT-05. Saldos/razão legíveis por todos os módulos consumidores, não só `logistica` (gatilhos e funções de leitura de Sanidade/Nutrição/Frota/Vendas dependem deles). FIN-07: títulos de nota de entrada, compra de animais, financiamento e Frota não passam pela alçada do pagar (decisão provisória — dono confirma). Colunas antigas banco/agencia/conta/chave_pix de `parceiros` ficam (vazias, com gatilho de redirecionamento) até o front novo ser publicado; depois removê-las. Validação ao vivo pela interface feita em 09/12/2026 com usuário descartável no tenant QA (perfil só Bovinocultura: API devolve vazio nas tabelas financeiras, 403 nas RPCs de painel; /painel sem KPIs financeiros; /relatorios sem Finanças/Vendas; banco do fornecedor só para quem escreve em Fornecedores); usuário e dados ZZ04 removidos. Fora do pacote (já existiam): consultas do painel a `contas_receber.data_pagamento` e `animais.data_saida` (colunas inexistentes) e `manejo_reproducao` (404); mapa categoria→plano de Relatórios usa "Bovinocultura" mas o plano tem "Pecuária" |
| PCT-04b (itens que o PCT-04 deixou de fora) | 09/12/2026 | ver git log (branch `feat/pct04-permissao-servidor`, "feat(seguranca): PCT-04b") | 20261221160000 (aplicada via `db query` em 09/12/2026, s; cenário `cenario_pct04_rpcs_restantes.sql`, 18 verificações OK no banco vivo) | **Anon fechado**: 70 funções SECURITY DEFINER eram executáveis sem login e várias passavam pela guarda `auth.uid() IS NOT NULL AND …` com sessão nula (confirmado: `rpc_delete_health_event` executava o corpo só com a chave pública); agora só `authenticated`/`service_role`, exceto `register_new_tenant` e `check_ip_banned`. Guardas em `recalcular_custos_animal` e `rebuild_kardex_fn` (chamada direta exige `logistica:write`; pelo gatilho segue igual), leitura de `get_lotes_estoque` e `get_saldo_insumos_deposito`, escrita de `categorias_sistema` e `fn_categoria_financeira` | Encaminhados: restrição por fazenda → **PCT-05**; quem lança não aprova / alçada geral → **PCT-06**; `delete_demo_tenant`, `suspend_user_account`, `block_ip_address` (já exigem super admin; só faltava fechar o anon) → **PCT-03**; `register_new_tenant`/`create_initial_tenant_and_farm` (cadastro) → **PCT-07**; `margem_romaneio`, `fn_consumo_por_lote`, `fn_simula_lotes` (INVOKER, falham para perfil sem leitura de estoque) → **PCT-14**; `get_dashboard_*` e demais RPCs de painel que só conferem o tenant, e os erros já existentes do painel (colunas `contas_receber.data_pagamento` e `animais.data_saida`, `manejo_reproducao` 404) e o mapa categoria→plano de Relatórios ("Bovinocultura" x "Pecuária") → **PCT-12**. `lgpd_*` conferido: exigem administrador (`fn_lgpd_exige_admin`), sem lacuna. Sem pacote, decisão do dono: usuário de Vendas que cancela nota com baixa de estoque ainda exige `logistica`/`compras` com delete; remover as colunas antigas de banco em `parceiros` depois do front novo |
| PCT-04c (decisões do dono sobre as pendências do PCT-04) | 09/12/2026 | ver git log ("feat(seguranca): PCT-04c") | 20261221170000 (aplicada via `db query` em 09/12/2026; cenário `cenario_pct04_cancelar_nota_estoque.sql`, 7 verificações OK; os 8 cenários do PCT-04 passam no banco vivo) | **Cancelar nota de saída devolve o estoque para quem tem Vendas**: `cancelar_nota_saida` deixou de exigir `logistica`/`compras` com delete para estornar a baixa da própria nota (a permissão que vale é `comercial_pedidos:write`; o sinal `tauze.estorno_pelo_documento` já impede estornar movimento avulso — testado: Vendas com exclusão continua sem estornar consumo avulso). Sem a migration o cancelamento por Vendas falhava | **Alçada do pagar (FIN-07)**: decisão do dono — por ora NÃO se aplica a títulos de nota de entrada, compra de animais, financiamento e Frota; segue como está. **Colunas antigas de `parceiros` (dados bancários)**: remover depois que o front novo estiver publicado (autorizado). Achado, fora do escopo: o botão Excluir nota em `Sales/Invoices.tsx` chama `estornar_movimentacoes_por_origem` direto e o servidor recusa ("cancele a nota em Vendas") para qualquer perfil quando a nota tem baixa de estoque — a exclusão deveria apontar para Cancelar (tratar no pacote de Vendas/VEN) |
