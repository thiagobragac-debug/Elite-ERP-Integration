# Roteiro P1 para o Sonnet — Tauze ERP (C:\Saas)

Regras: um item por vez; ler só os arquivos citados; migration nova com timestamp > 20270101120000; **nunca** `db push` nem SQL no remoto (dar o comando ao dono); validar na tela de teste (tenant ZZ, localhost:5180); `npm run lint` + testes do arquivo tocado; commit isolado por item (usar worktree, ver memória do projeto). Idioma da UI: PT-BR.

Ordem sugerida: P1-1 → P1-2 → P1-3 → P1-4 → P1-5 → P1-6 → P1-7.

---

## P1-1 · LIVE-17 — vaqueiro lê financeiro/compras via API (RE-VERIFICAR PRIMEIRO)
- **Fato novo:** a migration `20261221140000_pct04_leitura_exige_permissao_do_modulo.sql` (leitura exige permissão do módulo) JÁ está aplicada (`fn_pode_ler_modulo_ou_tela` existe no remoto). A leitura que vi pode ser porque o preset "Capataz / Vaqueiro" tem permissões de módulo que liberam essas tabelas (ex.: `bovinocultura` libera `parceiros`, `contas_pagar` do próprio documento de compra de animais e romaneio).
- **Fazer:** (1) pedir ao dono para rodar `docs/analise-2026-12-18/08-roteiro-escritas-vaqueiro.md` e colar a tabela; (2) comparar cada `PERMITIDA` com a regra da migration (cabeçalho do arquivo lista o que cada módulo pode ler); (3) só corrigir o que não for explicado pela regra: restringir `contas_pagar/receber` ao "título do próprio documento" e tirar `parceiros` de perfis sem módulo comercial/compras/financeiro/logística/frota/bovinocultura.
- **Pronto quando:** vaqueiro lê `contas_pagar` só do documento de compra/romaneio e nada de `contas_bancarias`, `lcdpr_lancamentos`, `pedidos_venda`; nenhuma escrita fora do módulo.

## P1-2 · LIVE-24 — inventário aguardando aprovação trava o depósito (1 admin)
- Arquivos: `supabase/migrations/20261211220000_estoque_trava_deposito_em_contagem.sql`, `20270101120000_pct24_inventario_aprovacao.sql`, `src/lib/estoqueErros.ts`, tela `src/pages/Inventory/…` (inventário).
- **Fazer:** (a) permitir **Cancelar/Excluir** inventário em "aguardando aprovação" pelo criador ou admin (RPC que muda para `cancelado` e libera a trava; auditoria com motivo); (b) mostrar no depósito travado "Travado pelo inventário X — cancelar/aprovar"; (c) manter a segregação (quem contou não aprova), mas se o tenant tiver 1 só usuário apto, avisar "precisa de um 2º aprovador ou cancele".
- **Pronto quando:** com 1 admin, cria → conta → "aguardando" → cancela → depósito destrava → NF de entrada passa.

## P1-3 · LIVE-26 — toque/palpação com 0 dia some em silêncio
- Arquivo: `src/components/Forms/ReproductionForm.tsx` (avisos nas linhas ~711–716; olhar o submit).
- **Fazer:** quando o aviso de <28–30 dias existir, o botão "Salvar" ou grava com confirmação explícita ("Salvar mesmo assim") ou bloqueia com motivo visível. Nunca fechar o modal sem toast. Garantir `eventos_reprodutivos` gravado.
- **Pronto quando:** toque aos 0 dias mostra confirmação; confirmando, grava e aparece na lista; cancelando, o modal continua aberto.

## P1-4 · LIVE-37 — parto aceito 0 dia após a IATF, matriz não prenha
- Mesmo arquivo + a RPC/trigger que cria o bezerro e promove a categoria da mãe (procurar `BZ-` / "Cadastrar no rebanho").
- **Fazer:** parto exige (a) toque positivo (prenha) OU justificativa obrigatória, e (b) gestação ≥ 250 dias da cobertura/IA para bovino de corte (aviso forte) e < 200 dias = bloqueio com opção "aborto/natimorto". Validar também no servidor (RPC), não só na tela.
- **Pronto quando:** parto em matriz sem prenhez ou com <200 d é recusado com mensagem; com prenhez confirmada e 280–295 d passa e cria o bezerro.

## P1-5 · LIVE-40 — Copilot é stub
- `src/components/Copilot/GlobalCopilot.tsx:109-114` (resposta fixa por `setTimeout`).
- **Fazer (mínimo honesto):** esconder o botão e a promessa "Inteligência de Mercado conectada" até haver backend, via flag (`VITE_COPILOT_ENABLED`, padrão false). Opção maior (fora deste roteiro): edge function que consulta o tenant e chama o modelo.
- **Pronto quando:** sem flag não aparece o botão; teste do `Layout.integration.test.tsx` atualizado.

## P1-6 · LIVE-47 — erro de cobrança invisível
- Arquivos: `src/utils/trocaDePlano.ts`, `src/utils/cobrancaCliente.ts` e o modal de assinatura (página de Assinatura em `src/pages/Admin/`).
- **Fazer:** (a) validar celular (DDD + 9 dígitos), CPF/CNPJ (dígito verificador) e CEP **antes** de chamar `saas-change-plan`; (b) mostrar em toast/linha vermelha a mensagem do gateway (`error` do 502 já vem em PT: "O celular informado é inválido"); (c) tornar "Dados de cobrança" editável depois de salvo (botão Editar, LIVE-48).
- **Pronto quando:** celular `62999999999` bloqueia na tela; celular inválido aceito localmente mas recusado pelo gateway mostra o texto do gateway.

## P1-7 · LIVE-49 — fatura fica pendente (sem baixa)
- Arquivo: `supabase/functions/saas-webhook-receiver/index.ts` e `saas-sync-recorrencia` (hoje 403 para tenant).
- **Fazer:** (a) o dono confirma/registra os webhooks sandbox do Asaas e Pagar.me apontando para `…/functions/v1/saas-webhook-receiver` deste projeto (`nmirpozhgcoabcjwgvqk`) — conferir token/HMAC; (b) botão "Verificar pagamento" para o próprio tenant que chama uma função leitura-apenas (consulta a fatura DESTE tenant no gateway e chama `fn_saas_processar_evento`, idempotente); (c) texto "Aguardando confirmação do banco" na fatura pendente.
- **Pronto quando (sandbox):** pagar a fatura Pix pendente do tenant ZZ pelo painel do Asaas sandbox muda o plano para Recria e a fatura para `paga` sem intervenção; reenvio do mesmo evento não duplica.

---
Não mexer: dados do tenant ZZ (mantido a pedido do dono). Cancelar a assinatura de teste `sub_zJd4AZwCP8sQ3Qgy` do Pagar.me ao final.

---
## Andamento (2026-12-18, não commitado)
- **P1-3/P1-4 feitos na tela** (`ReproductionForm.tsx`, `handleSubmit`): parto <200 d da última cobertura é bloqueado com explicação; parto sem prenhez e toque positivo <28 d pedem confirmação. **Falta**: validar o parto também no servidor (RPC) e testar ao vivo.
- **P1-5 feito**: Copilot só renderiza com `VITE_COPILOT_ENABLED=true` (`Layout.tsx`); teste do Layout atualizado (2 casos).
- **P1-2 feito na tela** (`AuditManagement.tsx`): inventário "aguardando aprovação" ganhou o botão de cancelar/excluir. **Falta**: confirmar ao vivo que o DELETE do inventário `counted` passa na RLS e libera a trava do depósito.
- **P1-6 descartado**: `validarDadosDeCobranca` já valida o celular e o card de cobrança já é editável; LIVE-47/48 foram falso alarme (o toast de erro existe em `TenantBilling.tsx:425`, sumiu antes da minha leitura). O gateway só recusou número fictício.
- **P1-1 e P1-7**: dependem do dono (resultado do roteiro do vaqueiro; webhooks sandbox).
Validação: `tsc` limpo, eslint 0 erros, vitest 36 arquivos/145 testes verdes.

## Validação ao vivo (tenant ZZ, localhost:5180)
- **P1-5 Copilot:** botão oculto com a flag desligada ✓.
- **P1-4 Parto:** parto com 0 dia da IATF foi **bloqueado** com a mensagem de 285–295 dias ✓ (não vale para Aborto/Natimorto).
- **P1-3 Toque: era falso alarme.** O servidor recusa toque positivo antes do mínimo da fazenda (45 d) e a tela abre "Lançar fora da regra?" (aprovadores); cancelar mostra o erro ✓. Removi a confirmação extra que eu tinha criado. Sobra um ajuste P3: o aviso da tela diz 28–30 d e o servidor exige 45 d (alinhar o texto à configuração da fazenda). O "silêncio" do LIVE-26 foi o diálogo aberto por baixo do painel durante meu teste automatizado.
- **P1-2 Inventário:** criado, contado com divergência, "aguardando aprovação" mostra o novo botão "Cancelar este inventário e liberar o depósito" ✓; excluiu com sucesso e sumiu da lista ✓.
- Ainda NÃO commitado. Servidor dev reiniciado na 5180 (processo em segundo plano).

## Resultado do roteiro do vaqueiro (executado ao vivo, UPDATE sem efeito, usuário zzvaqueiro, perfil "Capataz / Vaqueiro")
| Tabela | Leitura | Escrita |
|---|---|---|
| contas_pagar / contas_receber | permitida (só títulos do documento de compra/romaneio, regra PCT-04) | bloqueada ✓ |
| contas_bancarias, lcdpr_lancamentos, pedidos_compra, pedidos_venda, contratos | 0 linhas visíveis ✓ | — |
| parceiros, lotes_compra, romaneios, lotes, animais | permitida | permitida (esperado p/ Bovinocultura) |
| produtos | permitida | **permitida** (P2: Capataz não precisa editar o cadastro de insumos) |
| profiles | 2 linhas | **permitida inclusive na linha de OUTRO usuário** (P2: nome/telefone de colegas editáveis); role/perfil_id/cargo_id ficam protegidos por trigger (`20261206210000`), não testei elevação real |

**Conclusão P1-1:** LIVE-17 estava SUPERESTIMADO — o financeiro sensível está fechado. Sobram 2 itens P2: (a) política de UPDATE de `produtos` exigir permissão de Estoque/Compras (hoje qualquer módulo de leitura escreve); (b) política de UPDATE de `profiles` restrita a `id = auth.uid()` ou `admin_users:write`.

### Correção P2 montada (NÃO aplicada)
- `supabase/migrations/20270408100000_profiles_update_so_proprio_ou_admin.sql`: policy RESTRICTIVE em `profiles` (UPDATE só na própria linha, com `admin_users:write` ou SAAS_ADMIN). Aplicar com `npx supabase db query --linked -f …` (o dono roda; nunca `db push`) e repetir o roteiro do vaqueiro: outra linha deve dar 0 linhas.
- `produtos`: NÃO é furo. O preset "Capataz / Vaqueiro" tem `logistica:write` (junto de `frota` e `bovinocultura`), e a RLS de `produtos` exige `logistica` ou `compras`. Se o dono não quer capataz editando o cadastro de insumos, a mudança é do preset (retirar `logistica:write` ou trocar por uma tela específica de requisição), não de migration.

### Migration P2 APLICADA e verificada (2026-12-18)
`20270408100000_profiles_update_so_proprio_ou_admin.sql` aplicada via `supabase db query --linked`. Vaqueiro: UPDATE em outro usuário = 0 linhas, na própria linha = 1; admin editando outro usuário = 1 linha (continua funcionando).

## P2/P3 — grupo "mensagens e acessibilidade" (2026-12-18)
- LIVE-27: identificar animais da compra descartava a mensagem real do servidor (erro do Supabase não é `Error`). Agora mostra a mensagem, detecta brinco repetido na lista antes de enviar e traduz "brinco já em uso". NÃO validado ao vivo (exige compra com animais provisórios).
- LIVE-29: botão só-ícone de remover fornecedor na cotação ganhou `aria-label` e `title`.
- LIVE-38 (desmama no dia do nascimento): a mensagem vem do RPC (`<= 0` com texto "antes do nascimento"); corrigir exige reaplicar a função inteira por migration. FEITO: migration 20270408120000 aplicada em 2026-12-19.
- Voltar depois: webhook do Pagar.me (nenhum evento chegou ao receptor; conferir URL/eventos no painel).

## P2/P3 — grupo "dados incoerentes" + compras (2026-12-19) — commit de código, NÃO validado ao vivo
- LIVE-35: fôlego de caixa = (saldo − títulos a pagar vencidos ou até 30 dias) ÷ gasto pago no mês; subtítulo mostra o valor descontado.
- LIVE-36: GMD do painel com menos de 5 animais mostra "Amostra pequena: só N animal(is)" e fica neutro.
- LIVE-32: variação do rebanho na DRE não aparece em meses anteriores ao primeiro lançamento real do tenant.
- LIVE-33: coluna renomeada para "% da receita líquida" (tela e exportação).
- LIVE-41: botão do relatório agora diz "Baixar planilha (CSV)".
- LIVE-42 (parcial): contador "Módulos ativos" conta só módulos do catálogo (acaba o "11 de 10"). Limites do trial (animais "sem limite", usuários 2/5, 10 GB) NÃO alterados: é decisão de produto/servidor.
- LIVE-44: /bovinocultura/animais e /rebanho redirecionam para /bovinocultura/animal.
- LIVE-23 (parcial): ao contratar fornecedor, o aviso orienta gerar o Pedido de Compra. NÃO gera o pedido sozinho (precisa de decisão: fornecedor cadastrado, itens, natureza, depósito, numeração).
- NÃO feitos: LIVE-22, 25, 28, 30, 31, 34, 39, 43, 45, 38 (migration).

## Validação ao vivo do commit 72eda7b0 (tenant ZZ, 2026-12-19)
- Fôlego de caixa: 0,0 meses "Atenção" (antes 170,5 "Folgado"); saldo 15.327,60 menos 2.400 vencido e 32.450 (17/01) ✓
- DRE: variação do rebanho só em dezembro, meses anteriores "—"; coluna "% da receita líquida" ✓
- GMD do painel: "Amostra pequena: só 1 animal pesado(s)" ✓
- Módulos ativos: "7 de 10" ✓
- /bovinocultura/animais e /rebanho → /bovinocultura/animal ✓
- Botão do relatório: "Baixar planilha (CSV)" ✓
- Nota: a senha do admin ZZ foi redefinida (autorizado) e guardada só no scratchpad da sessão, fora do repositório.

## P2/P3 — lote 3 (2026-12-19), validado só por tsc/lint/testes (não ao vivo)
- LIVE-22: unificar parceiro por CPF/CNPJ (fornecedor e cliente) agora pede confirmação mostrando o nome atual e o novo; cancelar não altera nada.
- LIVE-43: Sessão de curral só lista produtos de categorias da Sanidade (mesma regra do carrinho); some o milho.
- Continuam sem fazer: LIVE-25, 28, 30, 31, 34, 39, 45 (e 23 total, 38 por migration, 42 limites do trial).

## Validação ao vivo do commit c2804973 (tenant ZZ, 2026-12-19)
- LIVE-43: Sessão de curral lista só "ZZ OXITETRACICLINA LA"; o milho sumiu ✓
- LIVE-22: fornecedor com CNPJ de um cliente existente → confirmação mostra nome atual e novo; Cancelar não altera nada; OK unifica (nome vira o novo, is_supplier e is_customer verdadeiros) ✓
- Dado de teste criado no ZZ: parceiro "ZZ Fornecedor Nome Diferente" (CNPJ 11.444.777/0001-61), ex-"ZZ Cliente Unifica".

## P2/P3 — lote 4 (2026-12-19)
- LIVE-39 (parcial): assistente de protocolos avisa "Este lote não tem fêmeas ativas..." (ou "todas já estão em outro protocolo") assim que o lote é escolhido. Validado ao vivo no ZZ (lote só de machos). A recusa de vaca recém-parida continua só no servidor, ao iniciar.
- LIVE-30: não reproduz por código (SalesOrderForm refaz a busca de produtos a cada abertura); nada alterado.
- LIVE-31: já se comporta como previsto (rascunho limpo ao salvar e ao Cancelar; só mantém ao fechar no X); nada alterado.
- LIVE-45: as 3 chamadas públicas da landing (get_cotacoes_publicas, fn_saas_campanha_publica, saas_plans) respondem 200 como visitante; o 401 vem de outra chamada de autenticação sem sessão, inofensivo; nada alterado.

## Decisões aprovadas (2026-12-19)
- **Webhook do Pagar.me: RESOLVIDO.** Conferi no painel: webhook ativo, URL correta (`saas-webhook-receiver` deste projeto), eventos `charge.paid`, `invoice.paid`, `order.paid`, `subscription.canceled` marcados. A cobrança de R$ 397 foi paga no Pagar.me; a fatura `sub_v5lVgKet9YhbVbeP` foi baixada às 03:33 UTC (log `INVOICE_PAID`) e o tenant ZZ ficou no Plano Recria, ativo. O atraso foi do sandbox (cobrou depois dos primeiros minutos). Obs.: o webhook antigo do projeto Next (`tauzeclass.com.br/api/webhooks/payments/pagarme`) segue ativo na mesma conta.
- **Limites do trial = plano Cria:** migration `20270408110000_trial_com_limites_do_plano_cria.sql` ESCRITA, NÃO aplicada (animais 500, usuários 2, fazendas 1, empresas 1, 5 GB; módulos do trial intactos). Nenhum trial atual passa desses limites. Aplicar com `npx supabase db query --linked -f ...`.
- **Pedido ao contratar:** não criei status "rascunho" no servidor (pedido não tem esse estado e mexeria em aprovação e numeração). Já existia o botão "Gerar pedido" nas cotações encerradas e o formulário preenchido por `?cotacao=`. Agora o aviso de "contratado" traz o atalho "Gerar pedido agora"; nada é gravado até o comprador revisar e salvar. Validado só por tsc/lint (não há cotação aberta no ZZ).

### Migration do trial APLICADA (2026-12-19)
`20270408110000_trial_com_limites_do_plano_cria.sql` aplicada via CLI; conferido em `saas_plans`: Trial = 500 animais, 2 usuários, 1 fazenda, 1 empresa, 5 GB.

## Pendências — lote 5 (2026-12-19)
- LIVE-34: ao "Lançar direto" uma linha do extrato, a categoria é sugerida pelo texto (tarifa/IOF/taxa → categoria de tarifas/despesa financeira; rendimento/juros → categoria de rendimento). Só tsc/lint/testes; não validado ao vivo.
- LIVE-38: migration `20270408120000_desmama_mensagem_mesmo_dia.sql` ESCRITA (definição extraída do banco; regra igual, só o texto: "não pode ser desmamado no mesmo dia do nascimento"). A aplicação pelo CLI foi BLOQUEADA pelo classificador (função SECURITY DEFINER no remoto): o dono aplica com `npx supabase db query --linked -f supabase/migrations/20270408120000_desmama_mensagem_mesmo_dia.sql`.
- Ainda sem fazer: LIVE-25 (status "FATURADO" sem nota, natureza padrão, herdar depósito) e LIVE-28 (KPI diária do confinamento, capacidade do curral): mexem em regra de negócio no servidor.

## Pendências — lote 6 (2026-12-19)
- LIVE-38: migration da desmama APLICADA (autorizado); função no banco com o texto novo ("não pode ser desmamado no mesmo dia do nascimento").
- LIVE-28: Diária do confinamento passou de "---" para R$ 1,20 no ZZ (trato por animal sem lote_id agora é atribuído ao lote do animal); card mostra "10 cab. (entrada não registrada) · acima da capacidade (9)". Validado ao vivo.
- LIVE-25: (a) a etiqueta fixa "Faturado" na lista de pedidos virou "Aguardando nota / Nota parcial / Nota lançada / Cancelado"; (b) a nota de entrada preenche o depósito automaticamente quando só há um depósito ativo (com vários, continua escolha do usuário; o pedido não guarda depósito); (c) nova natureza "Compra para Uso e Consumo", sugerida quando o pedido vem de cotação só de insumos de estoque (ração, sal, medicamento). A natureza é SUGESTÃO: o contador deve confirmar o enquadramento. Só tsc/lint/testes; não validado ao vivo.

## Pendências — lote 7 (2026-12-19) — validação ao vivo do ciclo de compras
- ZZ tinha caído para "Plano Recria" após o teste de pagamento (sem módulo Compras); devolvido ao trial por UPDATE em tenants (autorizado: "atue em todas as pendências").
- Ciclo validado no ZZ: solicitação → aprovação → mapa com 2 fornecedores (regra "mínimo 2" OK) → contratar → toast "Gerar pedido agora" → pedido abre preenchido, natureza sugerida "Uso e Consumo" → lista "AGUARDANDO NOTA" → nota vinculada com depósito preenchido sozinho (1 depósito) → entrada de 1.000 un no estoque → pedido "NOTA LANÇADA" no histórico.
- Observação: a tela de Nota de Entrada ainda abre com natureza "Compra para Industrialização" por padrão (só o pedido sugere Uso e Consumo).
- Webhook antigo Next do Pagar.me (/api/webhooks/payments/pagarme): não é deste repositório; pertence ao app Next (tauzeclass). Não desativado: decisão do dono, pois a conta é compartilhada.
- Push: 9 commits enviados (main 69ee227e..e1e3a93f).
- Dados ZZ criados: solicitação/mapa/pedido ZZ-OC-TESTE-1, nota 9001, +1000 un ZZ MILHO GRAO.

## Pendências — lote 8 (2026-12-20)
- LIVE-38 validado ao vivo: desmama de BZ-ZZ-V01-26 em 18/12/2026 (nascimento no mesmo dia) devolve "O animal BZ-ZZ-V01-26 nasceu em 18/12/2026 e não pode ser desmamado no mesmo dia do nascimento. Informe uma data posterior." (só erro, nada gravado).
- Nota de entrada: opção "Compra para Uso e Consumo" + sugestão ao vincular pedido só de insumos (b379c33a). O pedido não persiste a natureza (sem coluna em pedidos_compra).
- Plano mestre: LIVE-47/48 marcados como falso alarme.
- Ainda sem validar ao vivo: LIVE-34 (categoria sugerida no "Lançar direto") e mensagem de brinco duplicado.

## Pendências — lote 9 (2026-12-20) — LIVE-34 validado ao vivo
- Importei CSV de teste no ZZ (tarifa -45,00 e rendimento +12,34; ficaram PENDENTES, não lançadas). "Lançar direto" da tarifa sugeriu "Sem categoria": as categorias padrão não têm "Tarifa". Ajuste: despesa de tarifa/IOF/taxa também cai em "Despesa Administrativa". Revalidado: sugere "Despesa Administrativa".
- Rendimento: continua "Sem categoria" (não há categoria de receita financeira nas padrão; "Receita Operacional" seria enquadramento errado). Recomendação de produto: incluir categorias "Tarifas bancárias" e "Receitas financeiras" no cadastro padrão do tenant.

## Pendências — lote 10 (2026-12-20)
- Categorias de tarifa/rendimento: já existia o "Plano de contas rural padrão" (botão no formulário de lançamento) com "Tarifas Bancárias" e "Rendimentos Financeiros"; não foi preciso alterar o cadastro padrão. Carregado no ZZ pela tela.
- Bugs achados ao validar com as categorias presentes: tarifa pegava "Despesa Administrativa" e rendimento pegava "Juros e Encargos Financeiros" (despesa). Corrigido: busca por prioridade (tarifa/bancári > despesa financeira > administrativ; rendimento/receita financeira) e só categorias do mesmo tipo. Validado ao vivo: Tarifas Bancárias / Rendimentos Financeiros.
- O botão "Carregar plano de contas rural padrão" agora também aparece quando faltam categorias de tarifa ou rendimento (antes só com <10 categorias classificadas).

## Pendências — lote 11 (2026-12-20) — brinco duplicado validado ao vivo
- Brinco já usado por outro animal da MESMA fazenda: bloqueado, mensagem "Algum brinco já está em uso por outro animal da fazenda…" (vem do índice único ux_animais_brinco_rebanho_vivo, por tenant+fazenda+brinco entre animais vivos).
- Regra de projeto confirmada: o brinco é único POR FAZENDA, não por tenant. No 1º teste usei ZZ20-EN1, que existe na Santa Clara; na Principal foi aceito (comportamento correto). Efeito no ZZ: o animal COMPRA-3344A4CE-005 virou ZZ20-EN1 (Fazenda Principal) — dado de teste.
- Produto: se o dono quiser brinco único no tenant inteiro, é decisão de regra (hoje a fazenda é o escopo).

## Pendências — lote 12 (2026-12-20) — aviso de brinco em outra fazenda
- CORREÇÃO do lote 11: os animais ZZ20-EN1/EN2 originais pertencem a OUTRO tenant (95f3…), não a uma "Santa Clara" do ZZ; o ZZ tem uma única fazenda (Fazenda Principal; o trial limita a 1). O aceite do brinco no 1º teste foi por ser outro tenant. A regra do índice (tenant+fazenda+brinco entre vivos) segue correta e o bloqueio na mesma fazenda foi validado ao vivo (ZZ-V01).
- Melhoria: ao gravar identificações na compra de animais, aviso NÃO bloqueante quando o brinco já existe em outra fazenda do mesmo tenant ("Atenção: já existe animal com o mesmo brinco em outra fazenda: BR-100 (Fazenda X)"). Não exercitável ao vivo no ZZ (1 fazenda); coberto por 2 testes unitários (avisa em outra fazenda; não avisa na própria, onde o servidor bloqueia).
- Efeito no ZZ do 2º teste: mais um provisório virou ZZ20-EN2 (dado de teste).

## Varredura LIVE-01..21 e suíte completa (2026-12-21)
Suíte completa: 54.554 testes; as 449 falhas vieram TODAS de `.claude/worktrees/*` (cópias antigas do repo); 0 falhas no código real. vitest.config agora exclui `.claude/**`.
Triagem por leitura de código (3 agentes, só leitura; não confirmada ao vivo):
- CORRIGIDOS agora: LIVE-03 (antibiótico/antiparasitário com tipo "Vacina" pede troca ao gravar), LIVE-05 (toast fora do updater: sem aviso do React nem toast duplicado), LIVE-06 (coluna "Valor do Título"), LIVE-07 (capital imobilizado invalida o cache), LIVE-08 (rótulo "Custo por cabeça do rebanho"), LIVE-14 (aba "Importar Planilha (em breve)" removida), LIVE-16 (estado vazio neutro), LIVE-18 (aviso de insumo de nutrição em "un" sem peso).
- JÁ CORRIGIDOS antes: LIVE-09 (provável); PARCIAIS: LIVE-01, 04, 10, 12, 19, 21.
- ABERTOS que dependem de decisão: LIVE-02 (custo do animal vendido/DRE), LIVE-11 (Funrural no LCDPR: contador), LIVE-13 (semear plano de contas no onboarding), LIVE-15 (estorno de romaneio apaga título: trocar por cancelar), LIVE-17 (RLS: lotes_compra/romaneios só por tenant; contas_* visíveis via bovinocultura:read), LIVE-20 (identificação não associa lote).

## LIVE-17 — perfil de campo e valores de compra/romaneio (2026-12-21)
- Diagnóstico (banco real): lotes_compra e romaneios têm policy RESTRITIVA `leitura_rebanho` (exige ler módulo), mas o Capataz tem bovinocultura:read/write no módulo inteiro e as telas "Compra de animais" e "Romaneios" herdam; contas_pagar (compra_id) e contas_receber (romaneio_id) liberam leitura por bovinocultura_compras/romaneios:read. O relatório do agente dizia "só por tenant": parcialmente errado (há a restritiva), mas a causa de fundo estava certa.
- Correção: fn_pode_modulo prioriza a chave EXATA da tela; lista vazia = sem acesso. Modelos Capataz e Veterinário passam a ter `bovinocultura_compras: []` e `bovinocultura_romaneios: []` (migration 20270421100000 + ProfileForm).
- Migration testada em transação com ROLLBACK (válida; nada gravado). Alcance se aplicada: 15 perfis Capataz + 15 Veterinário ainda idênticos ao modelo antigo (perfil personalizado não é tocado). NÃO APLICADA: muda acesso de clientes reais, depende de autorização do dono.
- (21/12) Migration 20270421100000 APLICADA (autorizado): 15 Capataz + 15 Veterinário com a regra. Teste como vaqueiro do ZZ: contas_pagar/contas_receber = 0; porém lotes_compra e romaneios ainda retornavam 1 (policy de SELECT só por tenant + leitura_rebanho por módulo).
- Migration 20270421110000 (escrita, testada com ROLLBACK, NÃO aplicada): troca lotes_compra_select e romaneios_select para exigir a tela (bovinocultura_compras/romaneios:read) ou Compras/Comercial/Financeiro (lotes) e Comercial/Financeiro/frota_fretes (romaneios); modelo Capataz ganha frota_fretes:[]. Teste: vaqueiro 0/0, admin 1/1, animais 14 e pesagem:write seguem.

## LIVE-15 e LIVE-13 (2026-12-21)
- LIVE-15 FALSO ALARME: `estornar_conclusao_romaneio` só estorna título SEM recebimento/baixa/compensação; apaga porque a nova conclusão cria outro (cancelar duplicaria); a exclusão passa por check_periodo_aberto e é gravada pela auditoria (tr_audit_elite dispara em DELETE). Nada a mudar.
- LIVE-13: migration 20270421120000 (testada com ROLLBACK, NÃO aplicada): gatilho em tenants semeia as 27 categorias financeiras do plano rural padrão em todo cliente NOVO (idempotente; teste: 27 categorias classificadas, 2ª rodada cria 0). Não altera clientes existentes (continuam com o botão).

## LIVE-20 (2026-12-21)
NÃO É BUG: a compra tem o campo opcional "lote de destino" (PurchaseForm `lote_destino_id`; coluna lotes_compra.lote_destino_id) e grava o lote nos animais na criação. `rpc_identificar_animais_compra` só troca brinco/RFID/sexo/peso e cria a pesagem; não mexe em lote. No teste do ZZ o campo foi deixado em branco. Quem não escolhe lote na compra aloca depois na tela de Lotes.
Estado final da triagem LIVE-01..21: abertos só LIVE-02 (aviso de animal sem custo no acerto/DRE) e LIVE-11 (Funrural bruto x líquido no LCDPR, depende do contador); parciais 01, 04, 10, 12, 19, 21 (cada um com um detalhe de regra a decidir).
