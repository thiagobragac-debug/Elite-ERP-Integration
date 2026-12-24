# Levantamento 01 — Rebanho, Sanidade e Reprodução (23/12/2026)

Somente leitura de código e do retrato atual do banco. Nada foi executado ao vivo.
Caminhos relativos a `C:\Saas\src`. Funções SQL citadas pelo nome (definição vigente).
Contagem: P0 = 2, P1 = 8, P2 = 16, P3 = 2.

Obs. para quem executar: toda mudança de função SQL entra como migration nova (nunca editar as antigas).

---

## SANIDADE

### SAN-01 — P1 (rebaixado no teste ao vivo, ver V-05) — Manejo PENDENTE de vários animais perde a lista de animais

- Evidência: `pages/Bovinocultura/components/QuickManejoModal.tsx:599-610` (2+ animais viram um item com `animal_ids`) e `:1189` (status "Pendente" disponível); função `register_health_event`; função `rpc_confirm_health_event`. Confirmado no código.
- Hoje: o servidor grava `sanidade` com `alvo_tipo='SELECAO'`, `animal_id` e `lote_id` nulos e, por ser PENDENTE, faz `CONTINUE` antes de inserir em `sanidade_animais`. Os ids se perdem. Na confirmação, `rpc_confirm_health_event` só trata `lote_id` ou `animal_id`: marca REALIZADO com zero animais, sem baixa de estoque, sem custo e sem carência por animal.
- Deveria: o agendamento guardar os animais escolhidos e a confirmação aplicar exatamente neles. Sem isso o animal tratado fica liberado para abate (resíduo) e o histórico sanitário fica falso.
- Correção:
  1. Em `register_health_event`, quando `v_sel IS NOT NULL AND v_status='PENDENTE'`, antes do `CONTINUE`, persistir os ids. Preferir coluna nova `sanidade.alvo_animais uuid[]` (não usar `sanidade_animais`: o gatilho de custo e a carência olham essa tabela).
  2. Em `rpc_confirm_health_event`, ler `alvo_tipo` e `alvo_animais`; se `SELECAO`, iterar esses ids (apenas ATIVO/QUARENTENA), com o mesmo bloco de dose/custo do ramo de lote; se a lista ficar vazia, `RAISE`.
  3. Na confirmação, `RAISE` se não houver nenhum alvo (nunca gravar REALIZADO sem animal).
  4. Levantar registros já afetados: `alvo_tipo='SELECAO'` sem linhas em `sanidade_animais` e status PENDENTE ou REALIZADO.
- Verificar: Manejo Rápido com 3 animais, status Pendente; confirmar; deve haver 3 linhas em `sanidade_animais`, saída de estoque de 3 doses e os 3 em carência.

### SAN-02 — P0 — "Agendar" do calendário sanitário vira manejo do lote inteiro (B19 em macho/vaca adulta)

- Evidência: `pages/Bovinocultura/components/CalendarioSanitarioModal.tsx:164-190` (`const payload = g.lote_id ? [{...base, lote_id}]`); `rpc_confirm_health_event` (ramo `v_lote_id`: todos os animais ativos do lote); `fn_sanidade_pendencias_core` (a pendência é filtrada por categoria, sexo e idade). Confirmado no código.
- Hoje: o grupo contém só os animais pendentes (ex.: 12 bezerras de 3 a 8 meses), mas o agendamento grava o LOTE. Ao confirmar, todos os animais do lote recebem a vacina no sistema: estoque baixado por cabeça, carência e cobertura registradas para quem não podia tomar.
- Deveria: agendar apenas os animais do grupo. Brucelose B19 é só para fêmeas de 3 a 8 meses (PNCEBT); registro em macho ou adulta é infração documental e distorce cobertura, custo e estoque.
- Correção: em `agendar`, enviar um item com `animal_ids: g.animais.map(a => a.animal_id)` (um só animal: `animal_id`), depois de corrigir SAN-01. Em `fn_sanidade_pendencias_core`, no subselect `agendado`, considerar também `a.id = ANY(s.alvo_animais)`. Enquanto SAN-01 não sair, usar um item por `animal_id`.
- Verificar: lote misto com 2 bezerras pendentes; agendar, confirmar com dose; só as 2 em `sanidade_animais`.

### SAN-03 — P1 — Fila offline descarta o segundo manejo de seleção (mesmo produto, mesmo dia)

- Evidência: `lib/offlineJobHandlers.ts:182-262` (conferência `sentOnce` com chave `SEL|titulo|data|produto_id`, sem animais); `:803-826` já envia `client_uuid`. Confirmado no código.
- Hoje: curral vacina o lote A e depois o lote B com o mesmo produto e título. Se o envio de B tiver timeout (sinal fraco), o reenvio vê o registro de A, considera B já gravado e retorna `done`. B fica sem manejo, sem carência e sem baixa.
- Deveria: o reenvio confiar na idempotência do servidor (`register_health_event` já pula `client_uuid` gravado).
- Correção: em `executarManejoSanitario`, executar a conferência por animal/título apenas para itens sem `client_uuid` (`itens.every(i => i.client_uuid)` pula o bloco inteiro).
- Verificar: teste unitário: job `sentOnce` com `client_uuid` e um registro SEL igual já existente deve chamar a RPC.

### SAN-04 — P1 — Dose "por kg" fora do formato exato é tratada como dose fixa por animal

- Evidência: `fn_dose_para_estoque` (a regex de dose por peso exige número antes de kg/g: `/ 50 kg`). Confirmado no código.
- Hoje: "1 ml/kg", "1ml por 50kg", "1 ml para cada 50 kg" caem na segunda regex e viram 1 ml por animal. Estoque, custo e registro ficam muito abaixo do real e o campo aceita texto livre. ("0,2 mg/kg" também não é reconhecida: vira dose fixa ou erro de unidade.)
- Deveria: reconhecer as formas usuais de bula (ml/kg, mg/kg, "por", "a cada") ou recusar. Subdose registrada falseia rastreabilidade e controle de resistência.
- Correção: em `fn_dose_para_estoque`, normalizar `por|a cada|para cada` para `/` e aceitar número opcional antes de `kg` (ausente = 1). Se o texto contiver `kg` e não casar, `RAISE` com exemplo válido. Espelhar a mesma regra na conta "dose × nº de animais" da tela.
- Verificar: `fn_dose_para_estoque('1 ml/kg','ml',300)` = 300; `'1ml por 50kg'` = 6.

## REPRODUÇÃO

### REP-01 — P1 — "Nasceu" (Modo Campo) cadastra o bezerro sem registrar o parto da matriz

- Evidência: `pages/Bovinocultura/ModoCampo.tsx:320` leva a `/bovinocultura/animal?novo=nascimento`; `AnimalManagement.tsx:447-453` só abre o cadastro; `trg_animais_vincula_pais` só preenche `mae_id`/`pai_id`. Confirmado no código.
- Hoje: a mãe continua PRENHA, vira "parto atrasado", não soma parto nem IEP, fica bloqueada para IATF (regra PRENHA), a estação não conta natalidade e a desmama não muda a fase corretamente.
- Deveria: nascimento na fazenda ser um evento de parto (matriz + cria em um passo só).
- Correção: o botão "Nasceu" abrir formulário curto (matriz por brinco/chip, data, sexo, peso, brinco da cria opcional, viva/morta) chamando `register_reproduction_event_idem` com `tipo_evento='Parto'` e `crias` (já cria o animal via `reproducao_registrar_crias`), com fila offline (`guardarEventoReprodutivo`). No cadastro manual com origem "Nascido" e mãe informada, oferecer "Registrar o parto na matriz".
- Verificar: matriz prenha, usar "Nasceu": evento Parto criado, matriz PARIDA, cria com `parto_evento_id`.

### REP-02 — P1 — Diagnóstico de gestação nasce marcado "Prenha" para todas

- Evidência: `pages/Bovinocultura/components/BatchReproModal.tsx:282` (`diagnostico: 'Prenha'`, matrizes já selecionadas); `components/Forms/ReproductionForm.tsx:153,198,538` (mesmo padrão no individual). Confirmado no código.
- Hoje: salvar sem revisar grava o lote inteiro prenhe; taxa de prenhez 100%, vazias não são descartadas nem ressincronizadas.
- Deveria: resultado sem padrão, obrigatório por matriz (o protocolo já exige em `executar_etapa_protocolo`). Erro aqui custa um ciclo de vaca vazia comendo.
- Correção: iniciar `diagnostico: ''` / `resultado_diagnostico: ''`; opção "Selecione"; bloquear salvar enquanto houver matriz selecionada sem resultado, listando os brincos; mostrar contagem "X prenhas / Y vazias" antes de confirmar.
- Verificar: abrir diagnóstico em lote e salvar sem escolher: deve bloquear.

## REBANHO

### REB-01 — P1 — "Arrobas produzidas" soma animal morto, roubado e doado como produção

- Evidência: `rebanho_indicadores`, CTE `sai` (todas as saídas do período, sem filtrar `baixa_tipo`) somada em `carcaca_kg`. Confirmado no código.
- Hoje: produção = estoque final + saídas − inicial − entradas; um boi de 450 kg que morre continua contando como saída com 450 kg, então a perda não aparece e @/ha fica superestimada.
- Deveria: saídas produtivas = venda, abate, abate interno (e transferência). Morte e extravio não entram (a perda aparece sozinha); informar em linha própria "@ perdidas por mortalidade".
- Correção: na soma de `carcaca_kg`, `peso_saidas_kg` e `ganho_kg`, usar `sai` filtrado por `baixa_tipo IN ('VENDA','ABATE','ABATE_INTERNO','TRANSFERENCIA')` ou saída por romaneio de transferência; manter `causas` usando `sai` completo.
- Verificar: período com um animal só, que morreu: @ produzidas deve ser ≤ 0.

### REB-02 — P1 — Evolução mensal por categoria/era não encadeia de um mês para o outro

- Evidência: `fn_rebanho_evolucao_calc` (CTE `s`: a era é calculada na data FINAL, inclusive para o saldo inicial; não há coluna de mudança de categoria); `rebanho_fechar_periodo` grava esse resumo. Confirmado no código.
- Hoje: saldo final "0-12" de novembro difere do saldo inicial "0-12" de dezembro. O mapa fechado não bate por categoria, só no total.
- Deveria: saldo inicial classificado na idade em `p_ini - 1`, mais colunas "entrou por idade" e "saiu por idade". É o formato do mapa de gado usado por contador, banco e órgão de defesa.
- Correção: calcular `era_ini` (em `p_ini-1`, ou na entrada) e `era_fim`; contar saldo inicial e entradas em `era_ini` (entradas do mês na era da entrada), saídas e saldo final em `era_fim`, e emitir `mudanca_entrada`/`mudanca_saida` quando diferirem; incluir na fórmula de `diferenca`. Ajustar `pages/Bovinocultura/RebanhoEvolucao.tsx` e a mortalidade por categoria de `rebanho_indicadores` (base passa a incluir mudança de entrada).
- Verificar: dois meses seguidos com animal fazendo 13 meses: final(M) = inicial(M+1) em cada linha.

### REB-03 — P1 — Importação com coluna "categoria" congela a categoria para sempre

- Evidência: `rpc_importar_animais` (`categoria_manual` = categoria preenchida); `trg_animal_categoria` e `fn_atualizar_categorias` pulam categoria manual. A tela avisa em `AnimalImportModal.tsx:547`. Confirmado no código.
- Hoje: planilha de fazenda quase sempre traz categoria; a bezerra importada continua "Bezerra" aos 3 anos, errando calendário sanitário (filtra por categoria), inaptidão, lotação e relatórios.
- Deveria: categorias de ciclo de vida evoluem sozinhas; só categoria própria do cliente fica fixa.
- Correção: em `rpc_importar_animais`, `categoria_manual = categoria preenchida AND NOT fn_categoria_calculavel(categoria)`; atualizar o texto do modal. Oferecer caixa "manter categorias da planilha" (desmarcada).
- Verificar: importar fêmea "Bezerra" nascida há 20 meses: fica "Novilha".

### REB-04 — REFUTADO ao vivo: existe o job categoria-animal-diaria — Virada de categoria por idade não tem gatilho periódico visível (hipótese a testar ao vivo)

- Evidência: `fn_atualizar_categorias` não é chamada por nenhuma função do banco, por `src` nem por `supabase/functions`; `trg_animal_categoria` só roda quando muda sexo, nascimento, castração, partos, finalidade, peso ou categoria.
- Hoje (se não houver `pg_cron`): animal sem pesagem nunca envelhece no banco; a lista mostra a categoria calculada na tela, mas calendário sanitário e relatórios SQL usam a antiga.
- Deveria: recálculo diário.
- Correção: conferir `select * from cron.job`; se não houver, agendar `select public.fn_atualizar_categorias()` diariamente em migration.
- Verificar: comparar `animais.categoria` com `fn_categoria_do_animal(animais)` em produção.

---

## P2 (uma linha cada)

- REB-05 — Leituras de `pesagens` sem `deleted_at is null` (`WeightForm.tsx:266-510`, `WeightManagement.tsx:957`, `lib/pesagemCampo.ts:115`, `hooks/report-handlers/bovinocultura.ts:76,1237`): se o RLS não esconder excluídas, pesagem apagada volta como "último peso" e "Substituir" grava nela (hipótese: excluir e repesar no mesmo dia).
- REB-06 — `rebanho_indicadores`: lotação de meses passados usa `peso_atual` de hoje (CTE `ua`), e com filtro de fazenda os pesos usam a fazenda atual enquanto as cabeças seguem as transferências.
- REB-07 — Desfrute = (vendas+abates)/rebanho médio, sem descontar compras: rotular "taxa de saída comercial" ou mostrar também (vendas+abates−compras)/rebanho inicial.
- REB-08 — `calculate_herd_gmd` devolve 0 quando não há par de pesagens: deveria devolver nulo ("sem dados").
- REB-09 — `trg_sincroniza_peso_animal` preenche `data_ultima_pesagem` com nascimento/cadastro quando não há pesagem: esconde animal nunca pesado.
- REB-10 — Sem "saldo de implantação": o rebanho importado no go-live aparece como nascimentos/outras entradas no mapa.
- REB-11 — `fn_categoria_animal`: macho inteiro > 24 meses não reprodutor vira "Boi Magro/Gordo"; recém-nascido (0 mês) devolve nulo.
- REB-12 — Mês fechado impede confirmar ou cancelar manejo PENDENTE antigo (`trg_rebanho_periodo_sanidade`); o fechamento deveria listar os pendentes do mês antes.
- SAN-05 — Confirmar manejo de lote usa os animais de hoje (não os da data) e não grava `lote_pecuario_id` na saída de estoque, ao contrário do lançamento direto (`rpc_confirm_health_event`).
- SAN-06 — Excluir manejo realizado remove a carência só com permissão `delete`, enquanto reduzir carência exige `approve` (`rpc_delete_health_event` x `trg_sanidade_carencia_unica`): exigir `approve` e motivo se a carência estiver vigente.
- SAN-07 — Etapa de IATF não envia receituário (`executar_etapa_protocolo`): produto com receita obrigatória trava a etapa; já `register_reproduction_event` grava fármaco sem checar veterinário, receita ou lote.
- SAN-08 — Dose sem unidade é lida na unidade do estoque ("5" com produto em frasco = 5 frascos por animal): exigir unidade ou mostrar o total antes de salvar no Modo Campo (`CampoTratar.tsx`).
- SAN-09 — Sem depósito escolhido, `register_health_event` usa o depósito mais antigo da fazenda, não o que tem saldo do produto.
- REP-03 — `register_reproduction_event` não recusa data futura nem anterior ao nascimento da matriz (só o cliente valida).
- REP-04 — IATF em lote não envia `protocolo_nome` (`ReproductionManagement.tsx:439-475`): some da concepção por protocolo (`reproducao_concepcao_por`).
- REP-05 — Toque prenha sem dias e sem cobertura (monta a campo) é aceito e a previsão de parto parte da data do toque (`reproducao_painel`, "estimada"): exigir idade gestacional, como no protocolo.

## P3

- REP-06 — Natimorto não conta como parto (`recalcular_fase_reprodutiva`): novilha continua novilha.
- REP-07 — Gemelar macho+fêmea não marca a fêmea como provável freemartin (não reter como matriz).

---

## Integrações verificadas

- Sanidade → estoque (saída e estorno na exclusão): ok no lançamento direto; falha em PENDENTE de seleção (SAN-01).
- Sanidade → custo por animal/fase: ok.
- Sanidade → carência → embarque (`process_romaneio_embarque`) e abate interno (`rpc_baixar_animal`): ok; falha via SAN-01/SAN-03.
- Reprodução → rebanho (cria, peso ao nascer, pai/mãe): ok pelo parto; falha pelo "Nasceu" (REP-01).
- Reprodução → sanidade/estoque (hormônio e sêmen): ok, com ressalva SAN-07.
- Desmama → pesagem, lote, peso 205 e matriz: ok.
- Pesagem → peso atual, categoria, GMD: ok.
- Baixa → lote/pasto, histórico, caso clínico, período fechado: ok.
- Fechamento de mês → pesagem, sanidade, reprodução, movimentação, baixa: ok (ressalva REB-12).
- Importação → pesagem inicial, histórico, limite do plano: ok (ressalvas REB-03, REB-10).
- Parto x limite do plano: ok (nascimento nunca é recusado).

## Pontos fortes a preservar

- Travas de servidor: data futura/anterior à entrada, frasco vencido, dose obrigatória, lactante, carência protegida contra redução.
- Baixa com causa obrigatória, checagem contra último registro e estorno auditado.
- Importações "tudo ou nada" com erros por linha; pesagem com índice único por animal/dia.
- Fila offline com chaves de idempotência; pesagem em lote avisa duplicados.
- GMD por pares com janela, intervalo mínimo, corte de implausíveis e ajuste de jejum.
- Estação de monta: denominador de expostas, concepção por serviço, perda gestacional, kg desmamado por exposta.
- Travas reprodutivas (parto < 270 dias, toque precoce, IATF em prenha/pós-parto) com "forçar" por aprovação.

## Testes ao vivo sugeridos (tenant de teste)

1. SAN-01: Manejo Rápido, 3 animais, Pendente, confirmar; contar `sanidade_animais` e estoque.
2. SAN-02: agendar B19 pelo calendário em lote misto e confirmar.
3. SAN-04: lançar "1 ml/kg" em animal de 300 kg e ver a baixa.
4. REP-01: "Nasceu" no Modo Campo com matriz prenha; ver painel.
5. REP-02: diagnóstico em lote salvando sem alterar nada.
6. REB-01/02: mês com morte e virada de idade; conferir @ e encadeamento.
7. REB-04/05: `cron.job`; excluir pesagem e reabrir histórico.
