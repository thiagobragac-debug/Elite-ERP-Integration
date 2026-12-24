# Nutrição

## O que faz

A Nutrição guarda as dietas da fazenda, registra o que foi para o cocho e mostra quanto isso custou. Cada trato lançado dá baixa no estoque, divide o custo entre os animais do lote e alimenta os indicadores de consumo e de conversão. O módulo também registra a nota do cocho, sugere a quantidade do próximo trato e simula o resultado de uma dieta antes de usar.

Telas:

- **Bovinocultura > Nutrição** (`/bovinocultura/nutricao`), com quatro abas:
  - **"Dietas Ativas"** (`?tab=DIETAS`): fórmulas, custo e situação de cada dieta.
  - **"Matérias Primas"** (`?tab=INSUMOS`): ingredientes que estão no estoque, com saldo e custo médio.
  - **"Histórico de Tratos"** (`?tab=TRATOS`): tudo o que foi fornecido, com custo e sobra.
  - **"Leitura de Cocho"** (`?tab=COCHO`): nota do cocho por lote e trato do dia.
- **"Lançar trato"** (janela "Planilha de Trato (Nutrição)"): registro do fornecimento.
- **"Nova dieta"** (janela "Nova Dieta / Formulação"): criação da fórmula.
- **"Simulador"** (janela "Simulador Nutricional"): projeção de consumo, custo e ganho.
- **"Limites"** (janela "Limites e exigências da nutrição"): avisos de segurança da dieta.
- **Campo > "Trato"** e **Campo > "Nota de cocho"** (`/bovinocultura/campo`): lançamento no celular, inclusive sem sinal.

Quem tem acesso:

| Perfil padrão       | Ver | Lançar e editar | Excluir e estornar |
| ------------------- | --- | --------------- | ------------------ |
| Proprietário        | sim | sim             | sim                |
| Gerente da Fazenda  | sim | sim             | não                |
| Capataz / Vaqueiro  | sim | sim             | não                |
| Veterinário         | sim | sim             | não                |
| Administrador geral | sim | sim             | sim                |

Plano: a tela aparece quando o plano inclui a parte de Sanidade da Bovinocultura.

Com "todas as fazendas" escolhido no topo, a tela só consulta. Para lançar, escolha uma fazenda.

## Antes de começar

1. **Fazenda** escolhida no topo.
2. **Ingredientes** cadastrados no Estoque e com entrada lançada. A Nutrição não cadastra produto: na aba "Matérias Primas", o botão "Ir para Estoque" leva ao cadastro.
3. **Composição do ingrediente** no cadastro do produto: matéria seca, proteína (PB), energia (NDT), fibra (FDN), se é volumoso, carência e peso por unidade em kg. Sem o peso por unidade, um produto controlado em saco não vira kg e o trato é recusado.
4. **Depósito** com saldo.
5. **Dieta** com situação "Liberada".
6. **Lote** com animais ativos ou em quarentena na data do trato.
7. **Peso dos animais** atualizado. O consumo por peso vivo, a quantidade prevista e a divisão do custo dependem dele.

## Como usar

### Criar uma dieta

Onde: **Nutrição > "Nova dieta"**. São três etapas.

**Etapa "1. Identificação"**

1. Preencha "Nome da Dieta". O nome fica em maiúsculas.
2. Escolha a situação: "Liberada" ou "Bloqueada". Só a Liberada pode ser usada no trato.
3. Escolha o "Tipo de Formulação": Concentrado, Sal Mineral, Total Mix, Volumoso, Proteinado, Proteico-energético ou Semiconfinamento.
4. Informe a "Data de Vigência" e o que ela faz: "Bloquear uso antes da data" ou "Apenas informativo".

**Etapa "2. Composição & Custos"**

1. Adicione os ingredientes. A quantidade é a porcentagem da matéria natural, ou seja, do peso como o produto sai do depósito. No Sal Mineral, a quantidade é em gramas por cabeça por dia.
2. Confira o "Custo MN (R$/kg)". Ele é calculado com o custo médio atual de cada ingrediente.
3. Confira a "Matéria Seca (% MS)". Ela é calculada quando todos os ingredientes têm esse dado no cadastro.

**Etapa "3. Parâmetros & Revisão"**

1. Informe PB e NDT (não aparece NDT no sal).
2. Informe o "Consumo Esperado" e escolha a unidade:
   - porcentagem do peso vivo, em matéria seca;
   - gramas por cabeça por dia;
   - gramas por kg de peso vivo por dia.
3. Se quiser os avisos por categoria, informe categoria, peso médio e GMD que se espera. Dá para informar também fibra, volumoso e ureia.
4. Para a troca gradual de dieta, use "Adicionar passo de adaptação": cada passo tem uma dieta e um número de dias. A tela mostra o cronograma.
5. Clique em "Salvar Dieta".

O que é recusado:

- dieta sem ingrediente ou com ingrediente sem quantidade;
- matéria seca fora de 1% a 100%;
- consumo em branco;
- PB ou NDT fora de 0% a 100%.

**Fórmula que não fecha 100%:** se a soma dos ingredientes fica fora de 99,5% a 100,5% (exceto sal), a dieta é salva como Bloqueada. Corrija as porcentagens e mude para Liberada.

O preenchimento fica guardado como rascunho se a janela for fechada sem salvar.

### Entender os avisos da dieta

Os avisos não bloqueiam. Eles pedem conferência com o nutricionista ou o veterinário.

Onde configurar: **Nutrição > "Limites"**.

| Limite                    | Valor de partida |
| ------------------------- | ---------------- |
| Ureia, máximo             | 1% da MS         |
| FDN, mínimo               | 20% da MS        |
| Volumoso, mínimo          | 10% da MS        |
| Dias de adaptação do gado | 14               |

- Um limite em branco desliga o aviso.
- Em "Exigências por categoria", informe a faixa de peso, o GMD, a PB mínima e a NDT mínima de cada categoria.
- "Trato repetido exige motivo" obriga a justificar um segundo lançamento com o mesmo número de trato no mesmo dia e lote.

O sistema também avisa quando a dieta tem ionóforo, que é letal para cavalos, quando algum ingrediente tem carência e quando o consumo passa de 3,5% do peso vivo.

### Editar, arquivar ou excluir uma dieta

Onde: aba **"Dietas Ativas"**, botões da linha.

- **"Editar":** muda a fórmula daqui para frente. Os tratos já lançados mantêm a fórmula e o custo da época.
- **"Histórico":** abre o "Dossiê Nutricional", com os tratos feitos com a dieta.
- **"Excluir"** (exige permissão de excluir): dieta sem trato é apagada. Dieta com trato não é apagada; a tela oferece "Arquivar dieta", que tira a dieta de uso e mantém o histórico.

### Lançar um trato

Onde: **Nutrição > "Lançar trato"**. No celular: **Campo > "Trato"**.

**Etapa "1. Dados do Trato"**

1. Informe "Data do Trato". Data futura é recusada.
2. Se quiser, escolha "Lote (traz a dieta vigente)". O sistema preenche a dieta que o lote está usando.
3. Escolha a "Dieta Fornecida".
4. Escolha o "Depósito de Origem (Baixa de Estoque)". Cada ingrediente pode sair de um depósito diferente: veja "Sai de:". O sistema sugere o último usado.
5. Informe "Trato nº" (1 a 6), "Tratos por dia" e "Horário".

**Etapa "2. Distribuição por Lote"**

1. Escolha "Por Lote / Curral" ou "Por Animal Individual".
2. Monte a lista de uma destas formas:
   - "Ficha do dia": traz os lotes que usam a dieta, com o previsto preenchido;
   - "Repetir último trato": copia o lançamento anterior;
   - "Carregar Todos os Lotes";
   - "Adicionar Linha": um lote por vez.
3. Confira a coluna "Previsto (kg)". Ela diz se veio "pelo cocho" (nota do cocho) ou "pela dieta" (consumo esperado). "Usar o previsto" copia para o fornecido.
4. Informe "Fornecido (kg)". A coluna "Variação" mostra a diferença para o previsto.

**Etapa "3. Revisão & Confirmação"**

1. Confira o total e a "Baixa de Estoque por Ingrediente": quanto sai, o saldo atual e o saldo depois.
2. Se houver aviso de trato repetido, preencha "Motivo para repetir o trato" quando for pedido.
3. Clique em "Lançar Trato e Baixar Estoque".

Avisos que pedem confirmação:

- **"Trato fora do previsto":** diferença acima de 30%. Confira a balança do vagão antes de "Lançar mesmo assim".
- **"Trato fora do esperado":** a matéria seca do dia passa de 3,5% do peso vivo.
- **Plano do confinamento:** o ciclo do curral previa outra dieta nesse dia.
- **Adaptação:** o lote ainda está nos dias de adaptação.

O que o trato grava:

- saída do estoque de cada ingrediente, no depósito escolhido;
- custo dividido entre os animais que estavam no lote **na data do trato**;
- dieta vigente do lote;
- fase do custo: confinamento, se o lote estava em curral na data; recria, se não estava.

O que é recusado:

- dieta bloqueada, arquivada ou, quando a vigência bloqueia, usada antes da data;
- dieta sem ingrediente ou com ingrediente sem produto do estoque;
- produto cuja unidade não vira kg;
- lote sem animais na data;
- saldo insuficiente ("Saldo Insuficiente: Operação Bloqueada"), exceto se a conta permite estoque negativo;
- data futura.

### Lançar trato sem sinal

Onde: **Campo > "Trato"** ou a própria tela Nutrição. O lançamento fica guardado no aparelho e é enviado quando o sinal volta. A mesma regra vale para a nota do cocho e para a sobra.

Atenção: sem sinal o sistema não para para pedir a confirmação de consumo acima de 3,5% do peso vivo. Confira a quantidade antes de salvar. O desvio fica anotado no trato.

### Registrar a sobra de cocho

Onde: aba **"Histórico de Tratos" > "Registrar sobra de cocho"**.

1. Pese a sobra e informe em kg. O valor vai de zero ao que foi fornecido.
2. Salve. Para apagar, deixe em branco e salve.

A sobra entra na conta do consumo e da conversão. Ela não devolve estoque nem muda o custo.

### Corrigir a data de um trato

Onde: aba **"Histórico de Tratos" > "Mudar a data do trato"**. Exige permissão de editar.

1. Informe a data certa.
2. Confirme.

O custo é refeito com o preço da nova data e dividido entre os animais que estavam no lote nessa data. Data futura e data anterior à vigência que bloqueia são recusadas.

### Estornar um trato

Onde: aba **"Histórico de Tratos" > "Estornar trato (devolve o estoque)"**. Exige permissão de excluir.

1. Informe o motivo, com pelo menos 5 letras.
2. Confirme.

O estoque volta com o mesmo custo com que saiu e o custo some dos animais. Um trato marcado como "Trato antigo" não pode ser corrigido nem estornado: ajuste o saldo pelo inventário do Estoque.

Para corrigir **quantidade**, **dieta** ou **lote**, estorne e lance de novo.

### Dar nota do cocho

Onde: aba **"Leitura de Cocho"** ou **Campo > "Nota de cocho"**.

1. Escolha o "Dia". Marque "Só lotes confinados", se quiser.
2. No lote, abra "Dar nota do cocho".
3. Escolha a nota. Olhe o cocho antes do primeiro trato do dia:

| Nota | Situação       | Ajuste sugerido no próximo trato |
| ---- | -------------- | -------------------------------- |
| −1   | Lambido        | +5%                              |
| 0    | Limpo          | +5%                              |
| 1    | Quase limpo    | sem mudança                      |
| 2    | Sobra moderada | −5%                              |
| 3    | Muita sobra    | −10%                             |
| 4    | Quase intacto  | −10%                             |

4. Se precisar, mude "Ajuste do próximo trato (%)", entre −50 e +50, e escreva uma observação.
5. Clique em "Salvar nota".

Nota com data futura é recusada. Os três percentuais podem ser mudados em **Administração > Configurações > Bovinocultura > "Parâmetros Zootécnicos"**.

Os cartões da aba mostram "Cochos lidos no dia", "Eficiência do trato (7 dias)" e "Sobra de cocho (7 dias)".

### Usar o simulador

Onde: **Nutrição > "Simulador"**.

1. Escolha a dieta.
2. Em "Simular com Lote Real", escolha um lote para trazer cabeças e peso. Se o lote não tem pesagem, o peso vem zerado: digite.
3. Preencha cabeças, "Peso Entrada", "Dias de Trato", "Consumo de MS (% PV)", "GMD Alvo" e "Venda da @".
4. Escolha a base da arroba: "Carcaça" (15 kg de carcaça, com rendimento) ou "Viva" (30 kg de peso vivo).
5. Para ver o lucro, informe o preço de compra do animal e os outros custos. Sem a compra, a tela mostra só a margem sobre a alimentação.
6. Em "Comparar Dietas", escolha a Dieta B. Ela pode ter GMD e consumo próprios.
7. "Exportar Relatório PDF" gera o arquivo.

O simulador é uma projeção. Ele não grava nada.

### Ler os indicadores e exportar

- **"Dietas Formuladas":** quantidade de dietas.
- **"Diária média (R$/cab/dia)":** custo de trato dos últimos 30 dias por animal e por dia.
- **"Conversão Alimentar (CA)":** kg de matéria seca para cada kg de ganho.
- **"Consumo de MS (dieta total)"** e **"Suplemento a Pasto"**.
- Painel **"Custo por lote · últimos 30 dias":** custo do trato, diária por cabeça, GMD e custo da @ produzida. Aparece "sem pesagem" ou "sem ganho" quando falta base.

"Exportar" gera Excel (.CSV), Excel (.xlsx) ou PDF. Na aba de dietas saem as dietas; na de tratos, os tratos do período filtrado.

## Regras de cálculo

**Quantidade prevista pelo cocho.** Fornecido no último dia tratado, por cabeça, vezes as cabeças de hoje, mais o ajuste da nota.
Exemplo: 980 kg no último dia, mesmo número de cabeças, nota 2 (−5%). Previsto = 980 × 0,95 = 931 kg.
Só vale para a mesma dieta e para leitura da semana.

**Quantidade prevista pela dieta.** Depende da unidade do consumo:

- Porcentagem do peso vivo: consumo × peso × cabeças ÷ matéria seca. Exemplo: 2,5%, 4 bois de 400 kg, MS de 50% = 40 ÷ 0,50 = 80 kg.
- Gramas por cabeça: 120 g × 100 cabeças = 12 kg.
- Gramas por kg de peso vivo: 1 g × 300 kg × 100 cabeças = 30 kg.

**Matéria seca da dieta.** Média ponderada pela quantidade. Exemplo: 70% de silagem com 32% de MS e 30% de milho com 88% de MS = 48,8%.

**Divisão do custo entre os animais.** Pelo peso metabólico (peso elevado a 0,75). O animal maior come mais, mas não na mesma proporção do peso. Exemplo: 1.000 kg para um boi de 300 kg e outro de 600 kg = cerca de 373 kg e 627 kg. Sem peso, divide por igual.

**Custo do trato.** Quantidade de cada ingrediente × custo médio do estoque na data do trato. Insumo de terceiro guardado no seu depósito não gera custo para os animais.

**Eficiência do trato.** Fornecido ÷ previsto. A meta é ficar entre 95% e 105%.

**Conversão alimentar.** Kg de matéria seca consumida, já sem a sobra, ÷ kg de ganho, nos últimos 90 dias. Só conta dieta total. Exige 21 dias ou mais entre pesagens e trato lançado em pelo menos 80% dos dias. Sem isso aparece "Sem base".
Referência de partida: até 6 é excelente, até 7,5 é adequado, até 9 é alto. As faixas podem ser mudadas nos Parâmetros Zootécnicos.

**Custo da @ produzida, por lote.** Diária ÷ (GMD × rendimento ÷ 15).
Exemplo: diária de R$ 4,00, GMD de 1,5 kg e rendimento de 52%. São 0,052 @ por dia, então R$ 76,92 por @.

**Simulador.**

- Peso final = peso de entrada + GMD × dias.
- Kg de dieta por dia = peso médio × consumo (% PV) ÷ matéria seca.
- Conversão = matéria seca por dia ÷ GMD.
- Margem = @ ganhas × preço − alimentação.

Exemplo de peso: entrada 400 kg, GMD 1,5, 100 dias = 550 kg.

De onde vem cada número: peso, das Pesagens; preço dos ingredientes, do Estoque; rendimento de carcaça, dos Parâmetros Zootécnicos.

## O que este módulo envia e recebe de outros

| Ação                           | Módulo que muda | O que muda                                                       | Como desfazer                           |
| ------------------------------ | --------------- | ---------------------------------------------------------------- | --------------------------------------- |
| Lançar trato                   | Estoque         | Saída de cada ingrediente, no depósito escolhido                 | "Estornar trato (devolve o estoque)"    |
| Lançar trato                   | Animais e lotes | Custo de alimentação no animal, na data do trato                 | Estornar o trato                        |
| Lançar trato                   | Lotes           | Dieta vigente do lote                                            | Lançar trato com outra dieta            |
| Lançar trato em lote confinado | Confinamento    | Diária, custo do ciclo e ficha do ciclo                          | Estornar o trato                        |
| Lançar trato em lote confinado | Confinamento    | Trava a troca de lote e a exclusão do curral                     | Estornar todos os tratos do ciclo       |
| Lançar trato com carência      | Romaneio        | Animal fica bloqueado para abate até a liberação                 | Estornar o trato, se foi lançado errado |
| Mudar a data do trato          | Estoque e custo | Preço da nova data e animais da nova data                        | Mudar a data de novo                    |
| Registrar sobra                | Indicadores     | Consumo e conversão                                              | Deixar a sobra em branco                |
| Plano de dietas do curral      | Trato           | Aviso quando a dieta do dia é outra                              | Definido na entrada do curral           |
| Pesagem do animal              | Nutrição        | Previsto por peso vivo, divisão do custo, conversão e custo da @ | Corrigir em Pesagens                    |
| Entrada ou ajuste de estoque   | Nutrição        | Saldo e custo da dieta                                           | Estornar no Estoque                     |

## O que foi testado

| Assunto                                                     | Como foi conferido | Onde está a prova                                                              | Situação    |
| ----------------------------------------------------------- | ------------------ | ------------------------------------------------------------------------------ | ----------- |
| Nota do cocho, ajuste e quantidade prevista                 | Teste automático   | `src/utils/cocho.test.ts`                                                      | testado     |
| Nota sem sinal, guardada no aparelho                        | Teste automático   | `src/lib/cochoOffline.test.ts`                                                 | testado     |
| Composição, matéria seca e fechamento da fórmula            | Teste automático   | `src/utils/dietaComposicao.test.ts`, `src/components/Forms/DietForm.test.tsx`  | testado     |
| Custo da dieta pelo custo médio atual                       | Teste automático   | `src/utils/dietaCustoAtual.test.ts`                                            | testado     |
| Avisos de ureia, fibra, volumoso e adaptação                | Teste automático   | `src/utils/dietaNutricao.test.ts`                                              | testado     |
| Conversão, consumo de MS, suplemento                        | Teste automático   | `src/utils/indicadoresNutricao.test.ts`                                        | testado     |
| Contas do simulador                                         | Teste automático   | `src/pages/Bovinocultura/components/NutritionSimulatorModal.test.ts`           | testado     |
| Tela: abas, filtros e leitura de cocho                      | Teste automático   | `NutritionManagement.test.tsx`, `NutritionManagement.leitura.test.tsx`         | testado     |
| Trato com insumo de terceiro                                | Teste automático   | `src/components/Forms/BatchFeedForm.terceiros.test.tsx`                        | testado     |
| Trato, nota inválida ou futura, limite da sobra, permissões | Cenário de banco   | `supabase/tests/cenario_pct23_nutricao.sql`                                    | testado     |
| Custo só para quem estava no lote na data                   | Cenário de banco   | `cenario_pct33_nutricao.sql`                                                   | testado     |
| Mudar a data do trato                                       | Cenário de banco   | `cenario_pct33b_alterar_data.sql`                                              | testado     |
| Divisão do custo pelo peso                                  | Cenário de banco   | `cenario_pct33c_rateio_peso.sql`                                               | testado     |
| Custo da @ por lote (R$ 76,92 do exemplo)                   | Cenário de banco   | `cenario_pct33d_indicadores_lote.sql`                                          | testado     |
| Dieta vigente do lote                                       | Cenário de banco   | `cenario_pct33e_dieta_lote.sql`                                                | testado     |
| Depósito diferente por ingrediente                          | Cenário de banco   | `cenario_pct33f_deposito_por_insumo.sql`, `cenario_pct33i_silo_por_insumo.sql` | testado     |
| Peso por unidade e composição do produto                    | Cenário de banco   | `cenario_pct33g_composicao_e_unidade.sql`                                      | testado     |
| Versões da dieta                                            | Cenário de banco   | `cenario_pct33h_dieta_versoes.sql`                                             | testado     |
| Custo do trato no ciclo certo                               | Cenário de banco   | `cenario_lote7_custos.sql`                                                     | testado     |
| Carência que vem da dieta                                   | Cenário de banco   | `cenario_lote14_rebanho_e_estoque.sql`                                         | testado     |
| Dieta e trato pelas telas, na conta de teste                | Uso pelas telas    | `docs/analise-2026-12-23/02-PLANO-IMPLEMENTACAO.md` (rotina de 24/12/2026)     | testado     |
| Trato sem sinal, enviado de um celular de verdade           | Nunca testado      | Não há registro                                                                | não testado |
| Estorno e mudança de data pela tela, no banco real          | Nunca testado      | Não há registro                                                                | não testado |
| Simulador com lote real, pela tela                          | Nunca testado      | Não há registro                                                                | não testado |

Os cenários dos 14 lotes foram rodados em 24/12/2026. Os cenários com `pct` no nome são anteriores e não foram repetidos nessa data.

## Limites e pendências

- **Trato sem sinal** entra sem a confirmação de consumo acima de 3,5% do peso vivo. O desvio só fica anotado.
- **Trato com data antiga** confere o saldo de hoje, não o saldo daquele dia. O estoque pode ficar com um histórico negativo no passado sem aviso.
- O sistema não formula a dieta sozinho. Ele calcula e avisa; a fórmula é do nutricionista.
- Os limites e as exigências são referências. Ajuste com o responsável técnico.
- A nota do cocho é uma sugestão. Ela não muda o trato sem a sua confirmação.
- Quantidade, dieta e lote de um trato não são editáveis. Estorne e lance de novo.
- O kg fornecido é digitado. Não há, nesta tela, leitura direta da balança do vagão.
- Sem pesagem recente, a conversão e o custo da @ ficam sem base.

## Dúvidas comuns

**Por que a dieta não aparece no trato?**
Ela está Bloqueada ou Arquivada, ou a vigência ainda não começou. Abra a dieta e confira a situação e a data.

**Salvei a dieta como Liberada e ela ficou Bloqueada. Por quê?**
A soma dos ingredientes não fecha 100%. Corrija as porcentagens e salve de novo.

**O sistema diz que o produto não pode ser convertido em kg. O que faço?**
Informe o peso por unidade no cadastro do produto. Exemplo: um saco com 30 kg.

**O custo da dieta mudou sozinho. É erro?**
Não. Ele acompanha o custo médio do estoque. Os tratos antigos mantêm o custo do dia.

**Por que a conversão mostra "Sem base"?**
Faltam pesagens com 21 dias ou mais de intervalo, ou há muitos dias sem trato lançado.

**Lancei o trato no lote errado. Como corrijo?**
Estorne o trato, com o motivo, e lance no lote certo.

**O simulador mostra lucro diferente do fechamento do curral. Por quê?**
O simulador usa os números que você digitou. O fechamento usa o que foi lançado.
