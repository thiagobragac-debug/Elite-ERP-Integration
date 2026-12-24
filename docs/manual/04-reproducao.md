# Reprodução

## O que faz

A Reprodução acompanha a matriz da cobertura até a desmama do bezerro. Registra inseminação (IATF), monta natural, toque, parto, aborto, secagem e desmama. Controla a estação de monta, os protocolos de IATF com várias etapas e a taxa de concepção por touro, partida de sêmen, inseminador e protocolo. Quando a cria nasce, o próprio parto cadastra o bezerro no rebanho.

Telas:

- **Bovinocultura > Reprodução** (`/bovinocultura/reproducao`), com três abas:
  - **"Estação de Monta"**: período, matrizes expostas, touros e indicadores.
  - **"Previsão de Partos"**: gestações em andamento.
  - **"Protocolos"**: protocolos ativos e modelos ("Templates").
- **Detalhe do protocolo** (`/bovinocultura/reproducao/protocolos/...`): etapas e matrizes participantes.
- **Campo > "Nasceu"**: registro do parto no curral ou no pasto, também sem sinal.
- **Ficha do animal**: resumo reprodutivo da matriz ou do touro.
- **Administração > Configurações > Bovinocultura > "Parâmetros Zootécnicos"**: prazos e mínimos usados nas travas e nos avisos.

Quem tem acesso:

| Perfil padrão       | Ver | Lançar e editar | Excluir | Lançar fora da regra |
| ------------------- | --- | --------------- | ------- | -------------------- |
| Proprietário        | sim | sim             | sim     | não                  |
| Gerente da Fazenda  | sim | sim             | não     | não                  |
| Capataz / Vaqueiro  | sim | sim             | não     | não                  |
| Veterinário         | sim | sim             | não     | não                  |
| Administrador geral | sim | sim             | sim     | sim                  |

"Lançar fora da regra" exige permissão de aprovação em Reprodução. Nenhum perfil padrão tem; o administrador pode criar um perfil com ela.

Plano: a tela usa a mesma liberação de Sanidade da Bovinocultura. Com "todas as fazendas" escolhido, a tela só consulta.

## Antes de começar

1. **Fazenda** escolhida no topo.
2. **Fêmeas** cadastradas com brinco, raça e data de nascimento. A raça define os dias de gestação. O nascimento define a idade mínima.
3. **Lotes** de matrizes.
4. **Touros** cadastrados como machos, categoria Touro ou Reprodutor. Sêmen de fora pode ser só digitado.
5. **Sêmen e hormônios** no estoque, se quiser baixa automática. O sêmen precisa estar na categoria de sêmen.
6. **Parâmetros**, em "Parâmetros Zootécnicos". Os padrões são:

| Parâmetro                             | Padrão              |
| ------------------------------------- | ------------------- |
| "Dias mínimos pós-parto"              | 30 dias             |
| "Idade mínima da novilha (meses)"     | 14 meses            |
| "Peso mínimo (kg)"                    | 0 (não exige)       |
| Ultrassom, mínimo de dias após cobrir | 28 dias             |
| Palpação, mínimo de dias após cobrir  | 45 dias             |
| "Fêmeas por touro (máximo)"           | 30                  |
| Avisar parto próximo                  | 15 dias antes       |
| Avisar diagnóstico pendente           | 30 dias após cobrir |
| Avisar vazia sem cobertura            | 21 dias             |
| Avisar pós-parto sem cobertura        | 60 dias             |

## Como usar

### Registrar uma cobertura (IATF, inseminação ou monta)

Onde: **Reprodução > "Novo registro"**. Abre "Novo Evento Reprodutivo", em três etapas.

1. Em "1. Dados do Evento", escolha o tipo: "IATF / Inseminação" ou "Monta Natural".
2. Informe a data e escolha o "Animal / Matriz" (obrigatórios). Só aparecem fêmeas que estão no rebanho.
3. Deixe o status em "Concluído". Use "Agendado" para o que ainda vai acontecer.
4. Se avaliou, marque o ECC (escore de condição corporal), de 1 a 5, com meio ponto.
5. Em "2. Resultados", informe o "Método da cobertura", o touro e a "Partida de Sêmen".
   - Na inseminação há IATF, cio observado (IA), transferência de embrião (TE) e FIV.
   - Em TE e FIV, informe a doadora. A matriz do lançamento é a receptora.
6. Em "3. Fármacos", adicione sêmen ou hormônio do estoque, com quantidade e depósito.
7. Toque em "Salvar Evento".

O sistema grava o evento, calcula a previsão de parto, baixa o estoque e lança o custo na matriz. A tela mostra a partir de quando o ultrassom faz sentido (30 dias).

O que ele recusa:

| Situação                                | IATF   | Monta                    |
| --------------------------------------- | ------ | ------------------------ |
| Matriz com toque Prenha                 | recusa | recusa                   |
| Menos dias de parida que o mínimo       | recusa | só avisa                 |
| Abaixo da idade mínima                  | recusa | avisa e pede confirmação |
| Abaixo do peso mínimo                   | recusa | avisa e pede confirmação |
| Data futura com status Concluído        | recusa | recusa                   |
| Data antes do nascimento da matriz      | recusa | recusa                   |
| Animal macho, vendido, morto ou abatido | recusa | recusa                   |

Para cobrir de novo uma matriz que consta prenha, lance antes o toque "Vazia", o parto ou o aborto.

A tela também avisa, sem travar, quando já existe cobertura nos últimos 18 dias, quando o ECC está abaixo de 2,5 e quando o touro não tem exame andrológico válido.

### Registrar o toque

1. "Novo registro", tipo "Toque / Palpação".
2. Em "2. Resultados", escolha o "Diagnóstico": Prenha, Vazia ou Duvidosa. Ele vem em branco de propósito.
3. Escolha o método: palpação retal, ultrassonografia ou exame visual.
4. Se prenha, informe "Dias de Gestação" (1 a 300) e o número de fetos.
5. Salve.

Se a matriz não tem cobertura registrada nos últimos 330 dias, os dias de gestação são obrigatórios. Sem isso não há como prever o parto.

Toque prenha cedo demais é recusado: menos de 28 dias no ultrassom ou 45 na palpação (padrões). Quem tem permissão de aprovação vê "Lançar fora da regra?" e pode usar "Lançar mesmo assim".

### Lançar um lote inteiro

Onde: **Reprodução > "Lançamento lote"**.

1. Escolha o lote de matrizes. Lote só de machos não aparece.
2. Escolha o manejo: IATF, Monta, Palpação ou Parto. Secagem só aparece se houver vaca de leite.
3. Informe a data e os dados comuns: protocolo, touro, partida, método, técnico.
4. Na IATF, se quiser baixa, escolha "Sêmen do estoque (1 dose por matriz)" e o depósito. Em "Hormônio / fármaco do lote (por matriz)", adicione os produtos e a quantidade por animal.
5. Na "Lista de Matrizes", confira quem está marcado. Na cobertura, prenhas e recém-paridas vêm desmarcadas, com o motivo ao lado. Fêmeas abaixo da idade saem da lista.
6. No tronco, use o campo "Ler brinco e Enter". Ele marca a matriz e leva ao resultado dela.
7. Na palpação, escolha o resultado de **cada** matriz. No parto, escolha a condição, o sexo, o peso e o brinco da cria.
8. Confira o resumo e toque em "Lançar para N matrizes selecionadas".

O lote é gravado inteiro ou nada. Se uma matriz for recusada, nenhuma entra e a mensagem diz qual é. Sem sinal, cada matriz vai para a fila do aparelho.

Não há data futura no lote. Parto de gêmeos deve ser lançado pelo "Novo registro".

### Registrar um parto

1. "Novo registro", tipo "Parto".
2. Escolha a "Condição do Parto" (obrigatória): Normal, Complicado (Distocia), Aborto ou Natimorto.
3. Informe a dificuldade, de 1 (fácil) a 4 (cesariana).
4. Em cada cria, informe se nasceu viva ou morta, sexo, brinco e peso. Para gêmeos, toque em "Parto de gêmeos".
5. Deixe marcado "Cadastrar no rebanho", se a cria entra no rebanho.
6. Se houve, marque "Houve Retenção de Placenta?".
7. Salve.

O que acontece:

- a cria entra como Bezerro ou Bezerra, no lote e no pasto da mãe, com pai e raça tirados da cobertura;
- sem brinco, recebe um provisório no formato BZ, número da mãe e ano;
- se o lote da mãe está cheio ou não aceita o sexo da cria, ela fica sem lote e o sistema avisa;
- pai e mãe de raças diferentes geram cria "Cruzado (corte)";
- a matriz passa para lactação; a novilha vira Vaca no primeiro parto.

Travas do parto:

- menos de 240 dias depois da cobertura: o sistema pede para classificar como Aborto ou corrigir a data;
- menos de 270 dias desde o último parto: recusa;
- peso ao nascer fora de 0 a 90 kg: recusa;
- brinco já usado por outro animal: recusa.

As duas primeiras podem ser liberadas por quem tem permissão de aprovação. Se a matriz não consta prenha, a tela pergunta se deve registrar mesmo assim.

### Registrar o parto no campo

Onde: **Campo > "Nasceu"**.

1. Informe o brinco da matriz.
2. Confira a data do nascimento.
3. Marque o sexo, se nasceu viva ou morta, e, se tiver, o peso e o brinco.
4. Diga se precisou de ajuda para nascer. Se foram dois, toque em "Nasceram gêmeos".
5. Toque em "Registrar nascimento".

É o mesmo parto da tela Reprodução. Sem sinal, fica guardado no aparelho e sobe depois, uma vez só.

### Registrar um aborto

1. Lance "Parto" com a condição "Aborto".
2. O sistema pergunta "Investigar o aborto?". Se aceitar "Abrir caso e agendar exame", ele abre um caso clínico e agenda o exame de brucelose e leptospirose em Sanidade.

Com dois ou mais abortos em 30 dias na fazenda, aparece um aviso de possível surto. A matriz volta a constar vazia.

### Desmamar um lote

Onde: **Reprodução > "Desmamar lote"**.

1. Escolha o "Lote dos bezerros" ou "Bezerros sem lote".
2. Informe a "Data da desmama" e, se for o caso, o "Lote de recria".
3. A lista traz animais de até 15 meses com data de nascimento. Os de 90 a 365 dias ainda não desmamados vêm marcados.
4. Digite o peso de cada um. O peso é opcional.
5. Toque em "Desmamar N bezerros".

O sistema grava a data e o peso no bezerro, cria a pesagem do dia, calcula o peso ajustado a 205 dias, registra a desmama na mãe e muda o lote, se você escolheu um. A mãe sai da lactação quando a última cria do parto é desmamada.

Recusas: animal sem data de nascimento, animal de outra fazenda, data no dia do nascimento ou antes, peso fora de 30 a 500 kg, bezerro em quarentena quando há mudança de lote. Fora da idade usual ou já desmamado, a tela pede "Confirmar".

Bezerro sem mãe identificada é desmamado, mas não entra na conta da mãe. O aviso traz os brincos.

Para corrigir data ou peso: abra "Desmamar lote" de novo, escolha o lote em que o bezerro está, marque só ele, informe os dados certos e confirme. Para desfazer, exclua o evento de desmama na lista. O bezerro volta a constar como não desmamado, mas continua no lote atual e a pesagem do dia fica no histórico.

### Criar e acompanhar a estação de monta

Onde: **Reprodução > "Estação de Monta"**.

1. Toque em "Nova estação". Informe nome, início e fim (obrigatórios) e, se quiser, as metas de prenhez e de desmama. Toque em "Criar estação".
2. Na aba "Matrizes", toque em "Incluir matrizes". Escolha um lote inteiro ou uma matriz e a data de entrada. O sistema mostra quem não entrou e o motivo.
3. Na aba "Touros", toque em "Incluir touro". Escolha o touro, o lote em que ele fica, a entrada e a retirada.
4. Lance as coberturas e os toques normalmente. Quem recebe IATF ou monta dentro do período entra na estação sozinha.
5. Acompanhe em "Resumo" e "Indicadores".

Situação de cada matriz:

- **Pariu**, **Prenha**, **Abortou**;
- **Vazia no último toque**: ainda exposta, com a estação em andamento;
- **Falhada**: vazia depois do fim da estação, ou sem toque 60 dias depois do fim;
- **Sem toque**;
- **Saiu antes de 21 dias**: vendida ou morta cedo; não entra na conta.

"Falhadas para descarte" exporta a lista de candidatas.

Para tirar uma matriz, informe o motivo e a data. Ela continua na conta. Se foi incluída por engano, use "Foi incluída por engano: apagar da estação". Isso é recusado quando ela tem cobertura lançada.

O mesmo touro não pode estar em dois lotes no mesmo período. Macho castrado não entra. Excluir a estação não apaga coberturas nem toques.

### Montar e executar um protocolo de IATF

Criar um modelo: **"Protocolos" > "Templates" > "Novo template"**. Informe nome, tipo e etapas, com o dia em relação ao D0 e a ação (Fármaco, IA / Inseminação, Diagnóstico ou Observação). Uma etapa pode valer para "Todas", "Só vazias" ou "Só prenhas"; as duas últimas exigem um diagnóstico antes. No diagnóstico, "Prenhas encerram o protocolo aqui" tira as prenhas das etapas seguintes. Modelo com o selo "Em revisão técnica" deve ser conferido pelo veterinário antes do uso.

Iniciar: **"Protocolos" > "Novo protocolo"**.

1. Escolha o modelo.
2. Informe nome, data D0 e técnico.
3. Selecione as matrizes por lote, uma a uma ou "Lote + Ajuste".
4. Confira as datas e os insumos de cada etapa.
5. Toque em "Iniciar protocolo".

O sistema cria os eventos pendentes em Reprodução e em Sanidade. O estoque ainda não muda. Ele recusa matriz prenha, recém-parida, abaixo da idade ou do peso, de outra fazenda, já em outro protocolo ativo, ou com ECC abaixo do mínimo configurado.

Executar cada etapa: abra o protocolo e toque em "Executar próxima etapa".

1. Informe a data. Não pode ser futura nem anterior ao D0.
2. Confira os fármacos, as doses e o depósito. Na inseminação, informe sêmen, touro, partida e inseminador; use "Outro sêmen" na matriz que recebeu diferente. No diagnóstico, escolha o resultado de cada matriz.
3. Desmarque quem não foi manejada e escolha o motivo.
4. Se atrasou, marque a opção de reagendar as etapas seguintes.
5. Toque em "CONFIRMAR".

É na execução que o estoque baixa e o custo entra. As etapas seguem a ordem. Matriz pulada em etapa obrigatória sai do protocolo.

Corrigir:

- "Desfazer última etapa": pede o motivo e devolve os fármacos. Só vale para a última etapa. É recusado se a etapa tirou matrizes do protocolo.
- "Retirar": tira uma matriz, com motivo.
- "Incluir matriz": só antes da primeira etapa obrigatória realizada.
- "Cancelar Protocolo" (exige permissão de excluir): pede o motivo e cancela o que está pendente. Se há matriz com implante, pede para confirmar a retirada, que fica agendada em Sanidade.

### Usar os alertas

No alto da tela aparecem grupos: "Parto atrasado", "Parto próximo", "Diagnóstico pendente", "Repetir o toque" e "Sem nova cobertura". Toque no grupo para ver a lista, exportar ou abrir o lançamento em lote com as matrizes já escolhidas.

Se a fazenda tem estação cadastrada, "Sem nova cobertura" só aparece com uma estação em andamento.

### Ver a concepção e lançar o andrológico

1. Toque em "Concepção por touro, partida, inseminador e protocolo".
2. Escolha a comparação.
3. No mesmo painel, em "Exame andrológico do touro", informe brinco, data, resultado (Apto, Apto com restrição, Inapto) e veterinário. Toque em "Registrar exame".

O exame vale 12 meses por padrão. Touro sem exame válido gera aviso na cobertura, não bloqueio.

### Corrigir ou excluir um evento

- "Editar" muda data, resultado, touro, técnico e produtos. A lista de produtos nova substitui a anterior, com estorno e nova baixa. Precisa de internet. Mudar data, resultado ou dias de gestação passa de novo pelas travas de toque e parto.
- "Excluir" recalcula a situação da matriz.
- Ao excluir um parto, a cria sai do rebanho se não teve pesagem, manejo nem movimentação. Se já teve, ela fica e o sistema avisa.

### Consultar e exportar

A busca é pelo brinco da matriz. "Filtros Avançados" filtra por tipo, resultado, ECC, período, parto próximo e situação. "Dossiê" mostra o evento, a gestação e o próximo passo. "Exportar" gera CSV, Excel (.xlsx) ou PDF, até 5.000 linhas.

## Regras de cálculo

**Previsão de parto.** Data da concepção + dias de gestação da raça. A concepção vem, nesta ordem: da cobertura gravada; do toque menos os dias de gestação; da última cobertura em até 330 dias antes do toque. Sem nada disso, usa a data do toque e a tela marca "estimado pela data do toque".

Dias de referência: Nelore 290, Angus 283, Brangus 287, Cruzado (corte) 286, Girolando 281, Holandês 279. Raça sem referência: 285. A fazenda pode alterar por raça.

Exemplo: toque em 10/03 com 45 dias, Nelore. Concepção em 24/01. Parto previsto em 10/11.

**Cartão "Taxa de Prenhez".** Prenhas ÷ matrizes expostas. Expostas são as cobertas nos últimos 12 meses, há pelo menos 30 dias. Exemplo: 40 prenhas de 50 expostas = 80%. Se não há expostas, usa prenhas ÷ matrizes com diagnóstico, e o texto do cartão muda.

**"Partos Previstos (30d)".** Gestações ativas com previsão nos próximos 30 dias.

**"Intervalo Entre Partos".** Média de dias entre partos seguidos da mesma matriz. Aborto não conta. A meta mostrada é de cerca de 365 dias.

**Concepção por touro, partida, inseminador ou protocolo.** Prenhas ÷ (prenhas + vazias). Coberturas sem toque ficam fora. Exemplo: 100 coberturas, 48 prenhas, 32 vazias, 20 sem toque: 48 ÷ 80 = 60%. Vale o primeiro toque entre aquela cobertura e a próxima.

**Indicadores da estação.** Quase todos são divididos pelas matrizes expostas.

| Indicador                          | Conta                                        |
| ---------------------------------- | -------------------------------------------- |
| Taxa de serviço                    | matrizes inseminadas ÷ expostas              |
| Taxa de concepção da IATF          | prenhezes ÷ inseminações que já têm resposta |
| Taxa de prenhez                    | prenhas ÷ expostas                           |
| Perda gestacional                  | perdas ÷ diagnosticadas prenhas              |
| Taxa de natalidade                 | nascidos vivos ÷ expostas                    |
| Mortalidade até a desmama          | mortes de cria ÷ nascidos vivos              |
| Taxa de desmama                    | desmamados ÷ expostas                        |
| Bezerro desmamado por vaca exposta | quilos desmamados ÷ expostas                 |

Exemplo: 30 expostas, 20 prenhas, 20 desmamados com 3.800 kg. Prenhez de 66,7%, desmama de 66,7% e 126,7 kg por vaca exposta.

Inseminação sem toque passa a contar como falha depois de 60 dias. Prenhez sem parto há mais de 310 dias da concepção conta como perda.

**"Prenhez por ciclo de 21 dias".** O primeiro ciclo começa no início da estação. Prenhas ÷ expostas do ciclo.

**Peso ajustado a 205 dias.** (peso na desmama − peso ao nascer) ÷ idade × 205 + peso ao nascer. Exemplo: nasceu com 32 kg, 190 kg aos 200 dias: (158 ÷ 200) × 205 + 32 = 193,95 kg. Sem peso ao nascer, usa 30 kg e marca como estimado.

**Relação touro e vaca.** Fêmeas expostas do lote ÷ touros do lote. Acima do limite, a aba "Touros" avisa.

## O que este módulo envia e recebe de outros

| Ação                                  | Módulo que muda | O que muda                                    | Como desfazer                              |
| ------------------------------------- | --------------- | --------------------------------------------- | ------------------------------------------ |
| Cobertura, toque ou etapa com produto | Estoque         | Saída de sêmen ou fármaco                     | Excluir o evento ou desfazer a etapa       |
| Fármaco aplicado                      | Sanidade        | Manejo com carência                           | Excluir o evento ou desfazer a etapa       |
| Produto usado na matriz               | Custos          | Custo de reprodução do animal                 | Excluir o evento ou desfazer a etapa       |
| Parto com cria viva                   | Animais         | Novo bezerro, com mãe, pai, raça, lote e peso | Excluir o parto, se a cria não teve manejo |
| Parto                                 | Animais         | Novilha vira Vaca, sobe o número de partos    | Excluir o parto                            |
| Toque                                 | Animais         | Fase Prenha ou Vazia                          | Corrigir ou excluir o toque                |
| Aborto investigado                    | Sanidade        | Caso clínico e exame agendado                 | Encerrar o caso e excluir o agendamento    |
| Iniciar protocolo                     | Sanidade        | Manejos pendentes por etapa                   | "Cancelar Protocolo"                       |
| Desmama                               | Pesagem e Lotes | Pesagem do dia e mudança de lote              | Excluir a desmama; lote à mão              |
| Carência de leite (Sanidade)          | Reprodução      | Aviso "Leite em descarte"                     | Esperar o prazo                            |
| Baixa de animal (Animais)             | Reprodução      | Matriz sai das listas e do protocolo          | Desfazer a baixa                           |

## O que foi testado

| Assunto                                                        | Como foi conferido | Onde está a prova                                                                         | Situação    |
| -------------------------------------------------------------- | ------------------ | ----------------------------------------------------------------------------------------- | ----------- |
| "Nasceu" registra o parto, tira a prenhez e não duplica a cria | Cenário de banco   | `supabase/tests/cenario_lote3_sanidade_reproducao.sql`                                    | testado     |
| "Nasceu" sem sinal, natimorto e recusa do servidor             | Teste automático   | `src/lib/partoCampo.test.ts`                                                              | testado     |
| Data futura, antes do nascimento, prenha sem cobertura         | Cenário de banco   | `cenario_lote14_p2_por_modulo.sql`                                                        | testado     |
| Toque pelas telas, na conta de teste                           | Uso pelas telas    | `docs/analise-2026-12-23/02-PLANO-IMPLEMENTACAO.md` (rotina de 24/12/2026)                | testado     |
| Previsão de parto, alertas e intervalo entre partos            | Teste automático   | `src/utils/reproducao.test.ts`                                                            | testado     |
| Painel do servidor igual à regra da tela                       | Cenário de banco   | `cenario_pct32_reproducao_painel.sql`                                                     | testado     |
| Indicadores da estação                                         | Teste automático   | `src/utils/estacaoMonta.test.ts`                                                          | testado     |
| Incluir matrizes, touro em dois lotes, remover coberta         | Cenário de banco   | `cenario_pct22_reproducao.sql`                                                            | testado     |
| Situação reprodutiva e troca de Novilha para Vaca              | Cenário de banco   | `cenario_pct32_rep08_situacao_reprodutiva.sql`, `cenario_pct32_parto_categoria.sql`       | testado     |
| Mínimo de dias para toque prenha                               | Cenário de banco   | `cenario_pct32_diagnostico_minimo.sql`                                                    | testado     |
| Métodos de cobertura (IA, TE, FIV)                             | Cenário de banco   | `cenario_pct32_metodos_cobertura.sql`                                                     | testado     |
| Sêmen no estoque, andrológico e concepção por touro            | Cenário de banco   | `cenario_pct32_semen_andrologico.sql`                                                     | testado     |
| Custo do sêmen junto com hormônio na etapa                     | Cenário de banco   | `cenario_lote14_ano_da_fazenda.sql`                                                       | testado     |
| Desfazer etapa, retirar e incluir matriz                       | Cenário e teste    | `cenario_pct32_protocolo_corrigir.sql`, `src/pages/Bovinocultura/ProtocolDetail.test.tsx` | testado     |
| Peso ajustado a 205 dias                                       | Teste automático   | `src/utils/desmama.test.ts`                                                               | testado     |
| Alertas abrindo o lote pronto                                  | Teste automático   | `ReproductionAlerts.test.tsx`                                                             | testado     |
| Tela: botões por permissão, filtros, lote                      | Teste automático   | `src/pages/Bovinocultura/ReproductionManagement.test.tsx`                                 | testado     |
| Protocolo inteiro pelas telas, no banco real                   | Nunca testado      | Não há registro                                                                           | não testado |
| Estação de monta e desmama pelas telas, no banco real          | Nunca testado      | Não há registro                                                                           | não testado |

Os cenários dos lotes 3 e 14 foram rodados em 24/12/2026. Os cenários com `pct` no nome são anteriores e não foram repetidos nessa data.

## Limites e pendências

- **Natimorto** não conta como parto. A novilha com natimorto continua Novilha e o intervalo entre partos ignora o evento. A decisão está em aberto.
- **Freemartin:** a fêmea gêmea de macho não recebe marcação de infertilidade provável.
- **"Corrigir desmama (abre o bezerro)"** leva à ficha do bezerro, mas ali os dados da desmama só são mostrados. Corrija em "Desmamar lote".
- Excluir a desmama não devolve o bezerro ao lote anterior.
- Lote de parto aceita uma cria por matriz. Gêmeos vão pelo "Novo registro".
- A lista de desmama só traz animais de até 15 meses com data de nascimento.
- Lançar fora da regra depende de um perfil com permissão de aprovação.
- Os modelos de protocolo precisam ser conferidos pelo veterinário. O sistema não valida dose hormonal.

## Dúvidas comuns

**Por que a IATF foi recusada em uma vaca?**
A mensagem diz o motivo: prenha, recém-parida, nova demais ou leve demais. Corrija o histórico ou os parâmetros da fazenda.

**A vaca consta prenha, mas está vazia.**
Lance um toque com resultado "Vazia". A gestação anterior aparece como revertida.

**A cria nasceu e não tenho o brinco.**
Deixe em branco. O sistema dá um provisório. Troque na ficha do animal quando brincar.

**A taxa de prenhez do cartão é diferente da taxa da estação.**
O cartão olha as cobertas dos últimos 12 meses. A estação olha todas as matrizes expostas nela, inclusive as só postas com touro.

**O protocolo começou e o estoque não baixou.**
A baixa acontece quando cada etapa é executada.

**Pulei uma matriz por engano em uma etapa obrigatória.**
Ela saiu do protocolo. Essa etapa não pode ser desfeita. Lance o manejo dela por "Novo registro".

**O bezerro não aparece para desmamar.**
Confira se ele tem data de nascimento, se está no lote escolhido e se tem até 15 meses.
