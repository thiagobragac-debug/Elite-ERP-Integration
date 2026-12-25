# Rebanho

## O que faz

O módulo Rebanho guarda cada animal, onde ele está, quanto pesa e o que aconteceu com ele. Junta os animais em lotes, controla os pastos e calcula ganho de peso, lotação, mortalidade, desfrute e arrobas produzidas. É a base dos outros módulos: sanidade, reprodução, nutrição, compra, venda e custos usam o animal cadastrado aqui.

Telas:

| Menu                           | Endereço              | Para que serve                                                                                                                                                             |
| ------------------------------ | --------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Rebanho > "Painel"**         | `/rebanho/dashboard`  | Três abas: Visão geral (resumo do dia), Evolução (quantas cabeças havia, entraram, saíram e ficaram) e Indicadores (mortalidade, desfrute, arrobas, declaração de rebanho) |
| **Rebanho > "Animais"**        | `/rebanho/animal`     | Lista, cadastro, importação, baixa                                                                                                                                         |
| Ficha do animal ("Dossiê")     | `/rebanho/animal/...` | Tudo sobre um animal                                                                                                                                                       |
| **Rebanho > "Lotes"**          | `/rebanho/lote`       | Grupos de animais, metas e resultado                                                                                                                                       |
| **Rebanho > "Pesagens & GMD"** | `/rebanho/pesagem`    | Pesagens e ganho de peso                                                                                                                                                   |
| **Rebanho > "Pastos"**         | `/rebanho/pasto`      | Áreas, lotação, adubação, reforma                                                                                                                                          |

GMD quer dizer ganho médio diário, em quilos por dia. UA quer dizer unidade animal, igual a 450 kg de peso vivo.

Quem tem acesso, nos perfis padrão:

| Perfil                          | Ver | Lançar e editar | Excluir |
| ------------------------------- | --- | --------------- | ------- |
| Proprietário                    | sim | sim             | sim     |
| Gerente da Fazenda              | sim | sim             | não     |
| Capataz / Vaqueiro              | sim | sim             | não     |
| Veterinário                     | sim | sim             | não     |
| Comprador, Financeiro, Contador | não | não             | não     |

Cada tela tem a própria permissão, então o administrador pode liberar só Pesagens, por exemplo. No Painel, a aba "Evolução" segue a permissão de Animais; "Visão geral" e "Indicadores" seguem a do Painel. Quem não pode ver uma aba não a encontra na tela. Valores em reais só aparecem para quem pode ver o Financeiro.

Plano: as telas aparecem quando o plano inclui a parte correspondente do Rebanho. No Painel, "Visão geral" e "Indicadores" dependem do Painel no plano, e "Evolução", de Animais.

## Antes de começar

1. **Fazenda** cadastrada, com área total e área útil, e escolhida no topo.
2. **Raças** em **Configurações > Rebanho > "Raças"**. Também dá para criar a raça no cadastro do animal.
3. **Pastos**, com área e capacidade.
4. **Lotes**. O lote pode ter um pasto padrão.
5. **Parâmetros** em **Configurações > Rebanho > "Parâmetros Zootécnicos"**: peso do boi gordo, rendimento de carcaça, janela do GMD, quebra de jejum, idade de vaca, meses da seca e capacidade na seca. Se não mexer, valem os padrões citados em "Regras de cálculo".
6. Uma **planilha** com o rebanho atual, se for importar.

## Como usar

### Trocar de criação

Hoje só há bovinos, então este seletor não aparece para ninguém. Quando a fazenda tiver mais de uma criação, uma barra abaixo do título mostra o nome de cada uma. Toque para trocar.

- A escolha vale para todas as telas do Rebanho e fica guardada no aparelho, para cada fazenda. Em "Todas as fazendas" aparecem as criações de todas.
- O menu mostra só as telas que a criação usa. Animal, lote, confinamento e compra novos são gravados na criação aberta.
- Listas, médias, exportações e a escolha de lote ou de animal nas janelas trazem só a criação aberta. Dietas e estações de monta aparecem em todas.
- "Importar rebanho" aparece com bovinos ou búfalos abertos, e a planilha grava só a criação aberta.
- Pastos não tem o seletor, porque o pasto pode misturar criações. O Campo também não: procure pelo brinco ou pelo nome.

### Tropa: cavalos, muares e jumentos

Ainda não está aberta a clientes. Com a Tropa escolhida no seletor:

- O cadastro pede o **nome**. "Marca ou número" e peso são opcionais. Sem marca, o animal aparece nas listas pelo nome em maiúsculas, e dois animais vivos da mesma fazenda não podem ter o mesmo.
- **Tipo**: cavalo ou égua, burro ou mula, jumento ou jumenta. A categoria sai do tipo, da idade e do sexo: Potro, Potra, Égua, Cavalo, Garanhão, Burro, Mula, Jumento, Jumenta. Garanhão é o macho inteiro com a função "Reprodução".
- **Função**, **peão responsável** e **registro na associação** ficam no cadastro e na ficha.
- Burro e mula não entram em cobertura nem podem ser mãe ou pai. A cria de égua com jumento já nasce como burro ou mula.
- Sem peso lançado, a ficha mostra "Não pesado". No Painel e nos Indicadores não aparecem arrobas nem previsão de abate; no lugar das arrobas há "Animais no rebanho".
- Não há arroba, previsão de abate, lote, pesagem em massa, nutrição nem confinamento.
- Em Sanidade há dois manejos a mais: "Casqueamento / ferrageamento" e "Dentes". O calendário sanitário é separado do gado e tem um modelo próprio, que entra desativado para o veterinário revisar.
- Na cobertura, a idade mínima é de 24 meses e o descanso depois do parto é de 5 dias. Os mínimos das Configurações valem só para o gado.
- O que cada fazenda cria é marcado em **Administração > "Empresas & Fazendas"**.

### Búfalos

Ainda não estão abertos a clientes. Só búfalo de corte; leite não. Com os Búfalos escolhidos no seletor, as telas são as mesmas do gado, com estas diferenças:

- **Categorias**: Bezerro, Bezerra, Garrote, Novilho, Novilha, Búfala, Touro, Búfalo Magro e Búfalo Gordo. A fêmea passa a Búfala no primeiro parto ou com 42 meses.
- **Raças**: Murrah, Mediterrâneo, Jafarabadi e Carabao. O parto previsto usa a gestação da raça, entre 308 e 325 dias.
- **Arroba**: vale, com rendimento de carcaça de 50%. O rendimento e o peso do boi gordo das Configurações são só do gado.
- **Preço**: o sistema só tem a cotação do boi. Por isso o búfalo não mostra margem estimada, comparação com a CEPEA nem ponto de equilíbrio. O custo da arroba aparece normalmente.
- **Cobertura**: a partir de 18 meses e 30 dias depois do parto.
- **Calendário sanitário**: os modelos de cria, recria e engorda são os do gado, mas os itens são separados. Entram desativados para o veterinário revisar.
- A venda sai por **romaneio de embarque**, como a do gado.

### Ovinos e caprinos

Ainda não estão abertos a clientes. São duas criações separadas no seletor e um só limite de cabeças, que soma as duas. As telas são as mesmas do gado, com estas diferenças:

- **Categorias de ovinos**: Cordeiro, Cordeira, Borrego, Borrega, Ovelha, Carneiro, Capão e Ovino Gordo.
- **Categorias de caprinos**: Cabrito, Cabrita, Bodete, Marrã, Cabra, Bode, Capão e Caprino Gordo.
- **Parto**: aceita até quatro crias de uma vez, cada uma com sexo, brinco e peso. O parto é previsto para 150 dias depois da cobertura.
- **Peso**: aceita a partir de 0,5 kg. A balança por Bluetooth só lê a partir de 5 kg; abaixo disso, digite.
- **Desmama**: o peso é ajustado para 90 dias de idade, e não 205.
- **Venda**: não há arroba. No acerto do romaneio, escolha quilo de carcaça, quilo vivo, por cabeça ou valor fechado. A nota sai em quilos.
- **Confinamento**: não existe para estas criações nesta versão.
- **Calendário sanitário**: o modelo é próprio e entra desativado para o veterinário revisar. Ele não tem vermífugo, que vai pela nota de anemia.

#### Controlar vermes e anemia

1. Em **Rebanho > Sanidade**, abra a aba "Vermes e anemia".
2. Toque em "Avaliar lote" e escolha o lote e a data.
3. Compare a cor de dentro da pálpebra com o cartão e dê a nota de 1 (vermelha) a 5 (branca). Se fez exame de fezes, informe os ovos por grama.
4. Toque em "Gravar notas". Quem recebeu nota 3, 4 ou 5 já fica marcado.
5. Na barra do pé da página, toque em "Vermifugar". Se houver fêmea prenhe entre os marcados, a barra avisa para conferir a bula.

- Depois da dose, o animal sai de "Para vermifugar" sozinho.
- A avaliação vale 30 dias. Depois disso o animal volta para "Sem avaliação".
- "Avaliar descarte" mostra quem teve três notas de 3 a 5, ou oito doses, em seis meses.
- A avaliação precisa de sinal. Ela ainda não está no Campo.

### Ler o Painel do rebanho

Onde: **Rebanho > "Painel"**, aba "Visão geral". O botão "Sincronizar" recarrega os números. "Gerenciar rebanho" abre a lista de animais.

Cartões:

- **"Rebanho (cabeças)"**: animais ativos e em quarentena. Gado comprado que ainda não chegou não conta.
- **"GMD Médio (Rebanho)"**: ganho medido nas pesagens dos últimos 30 dias. Com menos de 5 animais avisa "Amostra pequena".
- **"Taxa de Lotação"**: UA por hectare e quanto isso é da capacidade.
- **"Animais em Carência"**: não podem ir para o abate. Toque para ver a lista e a data "Livre a partir de".
- Para quem vê o Financeiro: custo da arroba em estoque, custo da arroba produzida e margem estimada por cabeça.

Outros blocos:

- **"Previsão de abate"** em 30, 60 e 90 dias. Só entra gado de engorda de lote com GMD medido.
- **"Lotes sem pesagem recente"**: alerta após 35 dias no confinamento e 60 dias a pasto.
- **"Ganho de peso por semana (GMD)"**: gráfico de 30 ou 90 dias.
- **"Fila de manejo"**: até 15 manejos sanitários pendentes. "Ver agenda completa" abre a Sanidade.
- **"Taxa de prenhez"** e **"Autonomia do silo"**, que mostra a ração que acaba primeiro.

### Cadastrar um animal

Onde: **Rebanho > "Animais" > "Novo Animal"**. Abre "Cadastrar Novo Animal". O que foi digitado fica guardado se a tela fechar.

**Passo 1, "Identificação Básica"**

1. "Brinco Visual (Manejo)" (obrigatório).
2. "Brinco Eletrônico (RFID)": 15 números, ou deixe em branco.
3. Sexo e "Nascimento / Idade": data, ou idade em meses.
4. "Status de Entrada": Ativo ou Quarentena. Na quarentena, informe "Quarentena até".
5. "Raça" (obrigatória) e "Pelagem".
6. "Peso de Entrada (kg)", de 5 a 1.500, e "Data da pesagem".

**Passo 2, "Localização do Animal"**

1. "Fazenda de Destino" (obrigatória).
2. "Lote de Destino (Opcional)" e "Pasto (Opcional)".
3. "Data de entrada na fazenda" (obrigatória). Pesagem anterior a essa data será recusada.

**Passo 3, "Origem e Genealogia"**

- "Nascido na Fazenda", "Comprado (Entrada)" ou "Doação".
- Brinco da mãe e do pai: se existirem no sistema, a tela mostra "Vinculado ao cadastro".
- "Valor do animal na implantação (opcional)": use para o gado que a fazenda já tinha. Sem esse valor, a venda do animal vai parecer lucro puro.
- Número oficial (SISBOV, PNIB ou outro).

**Passo 4, "Classificação Zootécnica"**

- "Categoria": o sistema calcula sozinho. Se escolher outra, ela fica fixa até tocar em "Voltar ao automático".
- "Já pariu antes de entrar no sistema": marque para vaca que veio parida.
- "Finalidade" e "Condição reprodutiva" (Inteiro ou Castrado).

Toque em "Salvar Animal". Se informou peso, o sistema já cria a pesagem de entrada.

O que recusa:

- brinco igual ao de um animal **vivo** da mesma fazenda. O número fica livre quando o animal sai do rebanho;
- chip repetido na empresa, mesmo que o dono anterior tenha morrido;
- entrada no futuro ou antes do nascimento;
- mãe que não é fêmea, pai que não é macho, mãe mais nova que a cria;
- lote cheio, de outra fazenda, ou que não aceita o sexo; pasto em reforma ou em carência;
- cadastro acima do limite de animais do plano para aquela criação. Nascimento registrado como parto continua sendo aceito.

Cuidados:

- Comprou gado e quer gerar conta a pagar? Use **"Compras & Entrada"**, não este cadastro.
- Nasceu bezerro de vaca cadastrada? Registre o **parto**. O cadastro simples não baixa a prenhez da mãe.

Sem sinal, o cadastro fica guardado no aparelho e sobe depois.

### Importar o rebanho de uma planilha

Onde: **Animais > "Importar rebanho"**.

1. Toque em "Baixar modelo (.csv)" e preencha. Aceita .csv e .xlsx, até 10.000 linhas e 10 MB.
2. Obrigatório por linha: **brinco**, **sexo** (M ou F) e **raça**. Datas em DD/MM/AAAA.
3. Opcionais: brinco eletrônico, nascimento, entrada, castrado, peso, data da pesagem, categoria, lote, pasto, mãe, pai, origem, valor de compra, observação, nome, finalidade, pelagem, número oficial e status.
4. Envie o arquivo. A tela mostra linhas "Prontas", "Com erro" e "Com aviso".
5. Deixe marcada a opção de saldo de implantação se for o gado que a fazenda já tinha. Assim ele não aparece como nascimento nem compra na evolução.
6. Se quiser, informe um "Valor do animal na implantação" para quem veio sem valor.
7. Confirme. O sistema grava de 200 em 200. "Parar após este bloco" interrompe.

Linha com erro não entra. Baixe o "Relatório de erros", corrija e importe só essas linhas. Lote e pasto precisam existir com o mesmo nome.

Para trazer só pesos antigos, use **"Importar pesagens"**: brinco ou chip, data, peso e jejum, até 1.000 linhas. Se uma linha tiver erro, nenhuma é gravada.

### Encontrar e agir em vários animais

Abas da tela Animais: "No rebanho" (padrão), "Quarentena", "Em embarque / trânsito", "A chegar", "Saídas" e "Todos".

1. Busque em "Buscar por brinco, nome, chip, lote...".
2. Use "Filtros Avançados" para sexo, lote, raça, peso, idade, sem lote, sem pasto, sem pesagem há N dias, origem e finalidade.
3. Marque os animais, ou "Selecionar todos do filtro".
4. Escolha a ação na barra que aparece embaixo da página: "Manejo em Massa" (até 500), "Castrar", "Marcar descarte", "Colocar em quarentena", "Liberar da quarentena" ou "Registrar baixa".

Mudar o filtro limpa a seleção.

Na barra de filtros, o botão com escudo e número mostra **quantos animais estão em carência**. Verde: eles estão escondidos. Toque para mostrar ou esconder.

A exportação ("Excel (.CSV)", "Excel (.xlsx)", "PDF") traz todos do filtro, não só a página.

### Ações sobre o animal

| Ação        | Onde                    | Regras                                                                                                             | Como desfazer                                                        |
| ----------- | ----------------------- | ------------------------------------------------------------------------------------------------------------------ | -------------------------------------------------------------------- |
| Quarentena  | "Colocar em quarentena" | Data a partir de amanhã (sugere 14 dias) e motivo. Não muda de lote nem embarca, mas recebe trato e manejo         | "Liberar da quarentena", com motivo. Vencido o prazo, libera sozinho |
| Castrar     | "Castrar (N)"           | Só macho inteiro. Data não futura e método                                                                         | Editar o animal: "Condição reprodutiva"                              |
| Descarte    | "Marcar descarte"       | É só uma marca. O animal continua no rebanho                                                                       | "Desmarcar descarte": volta a finalidade de antes                    |
| Baixa       | "Registrar baixa"       | Morte, abate interno, roubo ou doação. Detalhes no manual do Modo Campo                                            | "Desfazer baixa" na ficha, com motivo                                |
| Excluir     | "Excluir"               | Só para cadastro errado. Recusa animal com baixa lançada, em romaneio ou em mês fechado. Pede permissão de excluir | Não há botão para desfazer                                           |
| Trocar chip | Editar o animal         | Pede o motivo                                                                                                      | Trocar de novo                                                       |

Venda e abate no frigorífico **não** são baixa: use "Embarques & Romaneios".

### Consultar a ficha do animal

Na lista, toque em "Dossiê". A ficha mostra:

- "Peso Atual", "GMD", "Previsão de Abate" e "Segurança Sanitária" (carência);
- curva de peso, desmama e peso ajustado aos 205 dias;
- "Extrato Financeiro (Custeio Diário)", para quem vê o Financeiro;
- dados cadastrais, ficha reprodutiva, filhos;
- "Linha do Tempo (Manejos)", com tudo o que aconteceu.

Botões: "Editar Animal", "Visualizar Rastreabilidade e Genealogia", "Baixar a ficha em PDF" e "Novo manejo".

Correções que ficam na ficha:

- **"Desfazer baixa"**: só para baixa lançada à mão (venda se desfaz no romaneio). Motivo com 5 letras ou mais. É recusado se a indenização já foi recebida.
- **"Registrar indenização"**: quando o dinheiro entrar, com laudo ou B.O. Só aí vira receita. "Desfazer indenização" volta atrás.
- **"Estornar mov. de lote"**: desfaz a última troca de lote. O pasto não volta sozinho.

### Criar e acompanhar um lote

Onde: **Rebanho > "Lotes" > "Novo lote"**.

1. "Nome do Lote" (obrigatório, não pode repetir), cor e "Finalidade do Lote".
2. "Fazenda de Destino" e "Data de Início" (obrigatórias). "Pasto Padrão do Lote (Opcional)" e "Ciclo Estimado".
3. Regras, se quiser: "Sexo Permitido", "Regime Alimentar" e "Exigir SISBOV / Eletrônico".
4. Metas: "Peso de Entrada", "GMD Alvo", "Peso Saída Alvo (kg)", rendimento, carcaça e "Capacidade" em cabeças (zero quer dizer sem limite).

Metas impossíveis são recusadas: saída menor que a entrada, GMD fora de 0,05 a 2,5 kg por dia, rendimento fora de 40 a 65%, carcaça que não combina com o peso. GMD acima de 2 só avisa.

O cartão do lote mostra alertas:

- superlotado, ou acima de 90% da capacidade;
- ciclo vencido, ou terminando em até 7 dias;
- GMD real abaixo de 85% da meta;
- peso-alvo previsto para mais de 7 dias depois do fim;
- animais em carência, lote vazio, cadastro incompleto.

Em "Detalhes" ficam ocupação, uniformidade, saúde dos últimos 90 dias e "Resultado do lote" (com Financeiro): custo da arroba produzida, custo por cabeça por dia, margem e perdas por morte.

Abas: "Lotes Ativos", "Pendentes" (compra que espera conferência, em "Processar agora"), "Finalizados" e "Arquivados".

**Encerrar:** esvazie o lote e, em "Detalhes", use "Encerrar lote". O sistema guarda o resultado final. Precisa de permissão para lançar em Lotes e para ver o Financeiro. Arquivar e excluir também são recusados com animais dentro.

### Pôr animais em um lote ou trocar de lote

- Animal **sem lote**: botão "Associar animais". Escolha o lote, a data, o motivo e os animais. Toque em "Revisar Associação (N)".
- Animal **com lote**: botão "Remanejar". Escolha origem, destino, data, motivo e animais, e confirme.

Regras:

- Só animal **ativo**. Quarentena precisa ser liberada antes.
- Lote de destino ativo, da mesma fazenda, com vaga e compatível em sexo e brinco eletrônico.
- Os animais vão para o pasto do lote de destino. Para manter o pasto, marque a caixa abaixo do lote.
- Data não pode ser futura nem anterior à última movimentação do animal.
- Carência só avisa.

Para outra **fazenda**, faça um romaneio do tipo Transferência em "Embarques & Romaneios". O sistema recusa a troca direta.

### Registrar pesagens

Onde: **Rebanho > "Pesagens & GMD"**.

**Uma pesagem:** "Novo registro".

1. Animal, por brinco ou chip.
2. Data e peso. Confira a comparação com a pesagem anterior a essa data.
3. Opcional: escore corporal de 1 a 5, tipo (Rotina, Entrada, Desmama, Sobreano, Saída), jejum e observação.
4. "Salvar Pesagem", ou "Salvar e Próximo" para seguir na fila.

Se já houver pesagem no dia, a tela oferece "Substituir". Variação acima de 30% pede confirmação. Peso fora da faixa da categoria é recusado.

**Muitas pesagens:** "Pesagem em massa". Está explicada no manual do [Campo](02-modo-campo.md). Um animal por vez, no curral: **Campo > "Pesar"**.

**Balança:** "Configurar Balança" liga a balança ao aparelho.

**Corrigir:** "Editar" ou "Excluir" na linha. O peso atual e o GMD são refeitos. Se era a única pesagem, o peso volta a ser o de entrada. Pesagem em mês fechado do rebanho não muda.

**"Performance do Lote"** mostra ganho médio, arrobas por cabeça, valor do lote (depois de "Definir preço da @"), classes de peso e os melhores animais. Conta o animal que estava no lote no dia da pesagem.

### Cadastrar um pasto

Onde: **Rebanho > Pastos > "Novo Pasto"**.

1. Obrigatórios: fazenda, "Nome do Pasto", "Área (ha)", capacidade em UA por hectare e "Forrageira / Capim".
2. Opcionais: coordenadas, "Contorno (arquivo KML)" (até 5 MB), degradação, custos por hectare, alturas de entrada e saída do gado, prazos de ocupação e descanso, "Re-adubar a cada (dias)".
3. Em pastejo rotacionado: número de piquetes, dias de ocupação e início da rotação. O botão de sugestão calcula os piquetes.
4. Topografia, solo, água, cerca e invasoras ficam "Não avaliado" até alguém preencher.
5. "Salvar Pasto".

Se a soma dos pastos passar da área da fazenda, o sistema mostra os números e pergunta se quer salvar mesmo assim.

A tela sugere a capacidade do capim nas águas. Exemplos: braquiária 1,5, mombaça e tanzânia 3, humidícola 1,2 UA por hectare. É referência, ajuste ao seu pasto.

### Movimentar o gado entre pastos

- Animal **sem pasto**: "Associar animais".
- Alguns animais de um pasto para outro: "Remanejar".
- **Lote inteiro**: em Lotes, ação "Mover de pasto". Muda os animais e o pasto do lote. É o caminho mais seguro.

Regras: pasto em reforma ou em carência recusa. Pasto em descanso pergunta e passa a "Em Pastejo". Superlotação só avisa. Outra fazenda recusa. A altura do capim na saída e na entrada é opcional.

### Adubar, roçar, aplicar herbicida ou medir o capim

Onde: **Rebanho > Pastos**, no cartão, botão **"Manejo / Rotação"**. Abre "Lançar Manejo de Pastagem".

1. "Tipo de Manejo": Adubação, Calagem, Roçada, Herbicida, Defensivo ou Medição de altura do capim.
2. Herbicida e defensivo: "Carência do produto (dias)" é obrigatória, de 1 a 365, conforme a bula.
3. Adubação: "Aguardar quantos dias para o gado entrar (opcional)", de 0 a 180. Vazio usa o padrão da empresa (3 dias).
4. Medição de altura: informe os centímetros.
5. "Produto do estoque (opcional)": escolha o depósito e a quantidade total, **ou** a dose por hectare.
6. "Área tratada (ha)": vazio é a área inteira.
7. "Máquina (opcional)" e horas. Precisa de permissão na Frota.
8. "Data da Intervenção" e, se quiser, a nova situação do pasto. "Manter" é o padrão.
9. "Confirmar Manejo".

O que grava: saída do estoque ao custo médio da data, custo do pasto, uso da máquina na Frota, última adubação e carência. Enquanto durar a carência, o cartão mostra "CARÊNCIA Nd" e nenhum animal entra.

O que recusa: data futura, área maior que o pasto, produto sem depósito ou sem quantidade, quantidade acima do saldo.

**Desfazer:** botão "Estornar manejo" no cartão. Escolha o manejo e o motivo. O produto volta ao estoque pelo custo original, as horas saem da Frota e a adubação e a carência voltam ao que eram. A situação do pasto (Pastejo, Descanso, Degradado) **não** volta: ajuste em "Editar".

### Reformar um pasto

Onde: botão **"Reforma Agronômica"** no cartão.

1. Tire o gado. O sistema recusa etapa com animais dentro.
2. Escolha a etapa: "1. Análise de Solo", "2. Correção (Calagem)", "3. Preparo e Plantio", "4. Controle (Pragas/Ervas)" ou "5. Estabelecimento".
3. Preencha data, máquina e horas, insumos com depósito e quantidade, e serviço de terceiros. O serviço pede fornecedor e vencimento e gera **conta a pagar**.
4. Toque em "Iniciar e Registrar 1ª Etapa" ou "Registrar Etapa". O pasto fica "Em Reforma".
5. No "Estabelecimento", escolha "Concluir Reforma (pasto passa para Descanso)". O custo por hectare e a data de formação ficam no pasto.

O custo dos insumos vem do estoque, não do que for digitado.

**Desfazer:** "Desfazer etapa" (precisa de permissão para excluir). Devolve os insumos e cancela a conta do serviço. É recusado se o serviço já foi pago: estorne o pagamento antes. Reforma concluída não se desfaz.

### Entender os avisos dos pastos

No alto da tela aparecem: "Superlotação", "Acima da capacidade da seca", "Em reforma com animais", "Ocupação acima do prazo", "Descanso cumprido (pronto)", "Troca de piquete", "Degradação a tratar", "Em descanso com animais", "Carência terminando" (3 dias ou menos) e "Adubação vencida" (só para pasto com "Re-adubar a cada" preenchido).

"Histórico" mostra entradas, saídas, manejos e alterações. "Excluir" é recusado enquanto houver animais, e o histórico é mantido.

### Conferir a evolução do rebanho

Onde: **Rebanho > "Painel"**, aba "Evolução".

1. Escolha "De" e "Até". O padrão é de 1º de janeiro até hoje, e o período escolhido vale também para a aba "Indicadores".
2. Leia da esquerda para a direita: saldo inicial, entradas, saídas e saldo final, por sexo e idade.
3. A coluna **"Diferença"** precisa ser zero.

"Mudou de faixa" é o animal que fez aniversário e passou, por exemplo, de "0 a 12 meses" para "13 a 24 meses". Não é entrada nem saída de gado.

Transferências entre fazendas só aparecem com uma fazenda escolhida. Com todas as fazendas, uma anula a outra.

**O gado antigo apareceu como nascimento?** Use "Marcar como saldo de implantação". "Desfazer" volta atrás. Ficam de fora animais comprados pelo sistema e os de parto registrado. Com mês fechado, reabra os meses antes.

### Ver indicadores e tirar a declaração

Onde: **Rebanho > "Painel"**, aba "Indicadores". O padrão é de 1º de janeiro até hoje.

Os 4 cartões mostram "Mortalidade", "Desfrute", "Lotação média" e "Arrobas produzidas". Em "Outros números do período" ficam "Arrobas por hectare por ano", "Arrobas perdidas" e "Idade e peso de venda e abate". Abaixo vêm o estoque por idade e as mortes por causa.

**"Declaração de rebanho"** gera um PDF com o estoque por sexo e idade na data final. Confira com o órgão do seu estado antes de usar como documento oficial.

### Fechar o mês do rebanho

Onde: **Configurações > Rebanho > "Fechamento do Rebanho"**. Precisa de permissão de Configurações.

1. Escolha o ano e a fazenda.
2. Toque em "Fechar" no mês. O mês precisa ter terminado, a diferença da evolução precisa ser zero e nenhum animal pode ter saído sem data.

Depois de fechado, ninguém inclui, altera ou exclui pesagem, manejo sanitário, evento reprodutivo, baixa ou movimentação daquele mês. Para corrigir, use "Reabrir" com o motivo. O motivo fica registrado.

## Regras de cálculo

Os valores em Configurações podem mudar os padrões abaixo.

**GMD (ganho médio diário).** Pesagem mais recente menos uma anterior com pelo menos 21 dias de diferença, dentro de 120 dias. Ganho acima de 3 kg por dia, para mais ou para menos, é descartado como erro.
Exemplo: 350 kg em 25/11 e 380 kg em 23/12: 30 kg ÷ 28 dias = 1,071 kg por dia.
No lote e no rebanho: soma dos ganhos ÷ soma dos dias. Vale para Animais, Lotes, Pesagens e ficha.

**GMD do Painel.** Usa só pesagens seguidas dos últimos 30 dias, sem exigir os 21 dias. Por isso pode ser diferente do GMD das outras telas.

**Jejum.** Quando uma pesagem é em jejum e a outra não, o peso cheio perde 4%. 400 kg cheio vira 384 kg.

**Arroba de carcaça.** Peso × rendimento ÷ 15.
Exemplo: 500 kg × 52% ÷ 15 = 17,33 arrobas. O rendimento vem de Configurações ou da raça.

**Previsão de abate.** (Peso-alvo menos peso atual) ÷ GMD.
Exemplo: de 400 para 480 kg, ganhando 0,8 kg: 100 dias. O alvo do macho é o "Peso Boi Gordo" (padrão 500 kg). O da fêmea é menor, conforme a raça.

**Categoria.**

| Sexo  | Situação                                   | Categoria                                     |
| ----- | ------------------------------------------ | --------------------------------------------- |
| Macho | até 12 meses                               | Bezerro                                       |
| Macho | 13 a 24 meses                              | Garrote (inteiro) ou Novilho (castrado)       |
| Macho | mais de 24 meses, inteiro, para reprodução | Touro                                         |
| Macho | mais de 24 meses, os demais                | Boi Gordo com 500 kg ou mais, senão Boi Magro |
| Fêmea | até 12 meses                               | Bezerra                                       |
| Fêmea | sem parto, até 36 meses                    | Novilha                                       |
| Fêmea | com parto, ou mais de 36 meses             | Vaca                                          |

O peso não muda a categoria da fêmea. O sistema refaz as categorias todo dia.

**Peso ajustado aos 205 dias.** (Peso na desmama menos peso ao nascer) ÷ idade × 205, mais o peso ao nascer. Sem peso ao nascer, usa 30 kg.
Exemplo: nasceu com 32 kg e pesou 190 kg aos 200 dias: 193,95 kg.

**Lotação.** Soma dos pesos ÷ 450 = UA. UA ÷ hectares = lotação.
Exemplo: 20 bois de 450 kg = 20 UA. Em 20 ha = 1,0 UA por hectare. Animal sem peso usa a média da categoria ou um valor padrão.

**Capacidade do pasto.** Área × capacidade por hectare. Na seca (abril a setembro, por padrão) vale 60%.
Exemplo: 20 ha × 1,5 = 30 UA nas águas e 18 UA na seca. Com 20 UA dentro: 67% nas águas, 111% na seca.
Etiquetas do cartão: "LIVRE" (vazio), "IDEAL" (até 80%), "ATENÇÃO" (80 a 100%) e "SUPERLOTAÇÃO" (acima de 100%).

**Piquetes.** Descanso ÷ ocupação, mais 1. Descanso de 30 dias e ocupação de 3: 11 piquetes.

**Mortalidade.** Mortes ÷ (saldo inicial + entradas).
Exemplo: 2 mortes, 4 no início e 4 entradas: 25%.

**Desfrute.** (Vendas + abates) ÷ rebanho médio, que é a média entre o saldo inicial e o final.
Exemplo: 1 venda e 1 abate, rebanho médio 4: 50%.

**Arrobas produzidas.** (Peso final + peso do que foi vendido ou abatido, menos peso inicial, menos peso das entradas) × rendimento ÷ 15.
Exemplo: ganho de 525 kg a 52% = 18,2 arrobas. Animal morto, roubado ou doado não soma. O que se perdeu aparece à parte em "Arrobas perdidas".

**Arrobas por hectare por ano.** Arrobas ÷ hectares de pasto × 365 ÷ dias do período. Sem área cadastrada, a tela pede "Cadastre a área dos pastos".

**Custo da arroba produzida do lote.** Custo operacional ÷ arrobas ganhas. A carcaça de entrada usa rendimento 4 pontos menor que o de saída.
Exemplo: 300 para 450 kg a 52%: (234 menos 144) ÷ 15 = 6 arrobas. R$ 900 ÷ 6 = R$ 150,00.

**Custo do pasto no animal.** O manejo é diluído em 365 dias e a reforma em 5 anos. Cada dia é dividido entre os animais que estavam no pasto, pelo peso (UA). É custo gerencial: não muda o Financeiro.

## O que este módulo envia e recebe de outros

| Ação                             | Módulo que muda                 | O que muda                                                    | Como desfazer                     |
| -------------------------------- | ------------------------------- | ------------------------------------------------------------- | --------------------------------- |
| Pesagem                          | Nutrição, Confinamento, Mercado | Peso para previsão de trato, dose, arrobas e valor do rebanho | Editar ou excluir a pesagem       |
| Baixa por morte ou roubo         | Custos, Indicadores             | Custo do animal vira perda do lote                            | "Desfazer baixa"                  |
| Indenização recebida             | Financeiro                      | Receita                                                       | "Desfazer indenização"            |
| Castração                        | Sanidade                        | Registro de cirurgia na linha do tempo                        | Editar o animal                   |
| Manejo de pasto com produto      | Estoque, Custos                 | Saída do depósito e custo no pasto                            | "Estornar manejo"                 |
| Manejo de pasto com máquina      | Frota                           | Horas de uso                                                  | "Estornar manejo"                 |
| Reforma com serviço de terceiros | Financeiro                      | Conta a pagar                                                 | "Desfazer etapa", se não foi paga |
| Troca de lote                    | Nutrição, Custos                | A partir da data, o animal divide o custo do novo lote        | "Estornar mov. de lote"           |
| Fechar o mês                     | Sanidade, Reprodução, Embarques | Trava lançamentos daquele mês                                 | "Reabrir", com motivo             |

O que o Rebanho **recebe**:

| De onde vem             | O que chega                                          |
| ----------------------- | ---------------------------------------------------- |
| Compra de gado          | Animais "A chegar", que entram no rebanho na chegada |
| Reprodução e Modo Campo | Bezerros nascidos, prenhez, desmama                  |
| Embarques e romaneios   | Saída por venda, abate ou transferência              |
| Sanidade e Nutrição     | Carência que impede o abate e custo no animal        |
| Estoque                 | Custo dos produtos usados no pasto                   |
| Frota                   | Custo por hora da máquina                            |

## O que foi testado

| Assunto                                                     | Como foi conferido                  | Onde está a prova                                                                                                     | Situação     |
| ----------------------------------------------------------- | ----------------------------------- | --------------------------------------------------------------------------------------------------------------------- | ------------ |
| GMD igual em Animais, Pesagem e Painel (um caso)            | Uso pelas telas                     | `docs/analise-2026-12-23/levantamento/05-testes-ao-vivo.md`                                                           | testado      |
| Peso absurdo recusado e queda grande pede confirmação       | Uso pelas telas                     | Mesmo arquivo                                                                                                         | testado      |
| Pasto cadastrado pela tela                                  | Uso pelas telas                     | `docs/analise-2026-12-23/02-PLANO-IMPLEMENTACAO.md` (Lote 13)                                                         | testado      |
| Pesagem, morte e evolução no banco real                     | Uso pelas telas                     | Mesmo arquivo, rotina de 24/12/2026                                                                                   | testado      |
| Evolução: um mês fecha onde o outro abre, mudança de faixa  | Cenário de banco                    | `supabase/tests/cenario_lote7_rebanho.sql`                                                                            | testado      |
| Morte não conta como produção; transferência entre fazendas | Cenário de banco                    | `supabase/tests/cenario_lote7_rebanho.sql`                                                                            | testado      |
| Saldo de implantação; lotação com o peso da época           | Cenário de banco                    | `supabase/tests/cenario_lote14_rebanho_e_estoque.sql`                                                                 | testado      |
| Baixa e embarque com data impossível; mês fechado na origem | Cenário de banco                    | `supabase/tests/cenario_lote14_ano_da_fazenda.sql`                                                                    | testado      |
| Metas impossíveis do lote                                   | Cenário de banco e teste automático | `supabase/tests/cenario_lote6_metas_do_lote.sql`, `src/utils/limitesZootecnicos.test.ts`                              | testado      |
| Mortalidade, desfrute, lotação e arrobas com conta manual   | Cenário de banco                    | `supabase/tests/cenario_pct31_indicadores.sql`                                                                        | testado (\*) |
| Brinco reaproveitado, quarentena, troca de fazenda          | Cenário de banco                    | `supabase/tests/cenario_pct13_rebanho.sql`                                                                            | testado (\*) |
| Quarentena vencida liberada sozinha                         | Cenário de banco                    | `supabase/tests/cenario_pct33p_quarentena_job.sql`                                                                    | testado (\*) |
| Data de entrada, castração, baixa, desfazer baixa, descarte | Cenário de banco                    | `supabase/tests/cenario_pct20_ciclo_animal.sql`                                                                       | testado (\*) |
| Mãe e pai, número oficial, troca de chip, estorno de lote   | Cenário de banco                    | `supabase/tests/cenario_pct31_rebanho.sql`                                                                            | testado (\*) |
| Indenização: prevista, recebida, desfeita                   | Cenário de banco                    | `supabase/tests/cenario_pct20f_indenizacao.sql`                                                                       | testado (\*) |
| Limite de animais do plano não barra nascimento             | Cenário de banco                    | `supabase/tests/cenario_pct32_limite_animais.sql`                                                                     | testado (\*) |
| Mover pasto, manejo com estoque, carência, altura, descanso | Cenário de banco                    | `supabase/tests/cenario_pct19_lote_pasto.sql`                                                                         | testado (\*) |
| Estorno de manejo e horas de máquina                        | Cenário de banco                    | `supabase/tests/cenario_pct19b_estorno_e_maquina.sql`                                                                 | testado (\*) |
| Lote e pasto só mudam pelos caminhos certos                 | Cenário de banco                    | `supabase/tests/cenario_pct20g_trava_lote_pasto.sql`, `cenario_pct20b_pasto_historico.sql`                            | testado (\*) |
| Desfazer etapa de reforma                                   | Cenário de banco                    | `supabase/tests/cenario_desfazer_etapa_reforma_pct09.sql`                                                             | testado (\*) |
| Adubo e reforma diluídos no custo do animal, pelo peso      | Cenário de banco                    | `supabase/tests/cenario_lote7_custos.sql` (PAS-03)                                                                    | testado      |
| Custo de máquina no pasto chega ao animal                   | Cenário de banco                    | `supabase/tests/cenario_pct38_custo_pasto.sql`                                                                        | testado (\*) |
| Movimentação em mês fechado recusada                        | Cenário de banco                    | `supabase/tests/cenario_pct31_mov_mes_fechado.sql`                                                                    | testado (\*) |
| Importação: pesagem de entrada                              | Cenário de banco                    | `supabase/tests/cenario_pct31_importacao_entrada.sql`                                                                 | testado (\*) |
| Importação: leitura e conferência da planilha               | Teste automático                    | `src/utils/animalImport.test.ts`                                                                                      | testado      |
| Categoria, brinco reutilizado, tipos de baixa               | Teste automático                    | `src/utils/animalUtils.test.ts`                                                                                       | testado      |
| GMD, arroba, meta de abate, faixa de peso, 205 dias         | Teste automático                    | `src/utils/zootecnia.test.ts`, `src/utils/desmama.test.ts`                                                            | testado      |
| Comparação com a pesagem anterior à data                    | Teste automático                    | `src/utils/referenciaPesagem.test.ts`                                                                                 | testado      |
| Alertas e projeção do lote; resultado do lote               | Teste automático                    | `src/utils/loteIndicadores.test.ts`, `src/utils/resultadoLote.test.ts`                                                | testado      |
| Seca, piquetes, KML, ocupação e descanso                    | Teste automático                    | `src/utils/pastagem.test.ts`                                                                                          | testado      |
| Avisos dos pastos                                           | Teste automático                    | `src/pages/Bovinocultura/components/PastureAlerts.test.ts`                                                            | testado      |
| Dose, quantidade e medição no manejo de pasto               | Teste automático                    | `src/components/Forms/PastureManejoForm.test.ts`                                                                      | testado      |
| Tela Animais: abas, filtros, exportação, permissões         | Teste automático                    | `src/pages/Bovinocultura/AnimalManagement.test.tsx`                                                                   | testado      |
| Formulários de animal e lote                                | Teste automático                    | `src/components/Forms/AnimalForm.test.tsx`, `LotForm.test.tsx`                                                        | testado      |
| Telas Lotes, Indicadores e Painel (com dados simulados)     | Teste automático                    | `LotManagement.test.tsx`, `RebanhoIndicadores.test.tsx`, `LivestockDashboard.test.tsx` (em `src/pages/Bovinocultura`) | testado      |
| Gravar uma importação de planilha pela tela                 | Nunca testado                       | O plano registra como pendente                                                                                        | não testado  |
| Rotação de pasto e reforma pelas telas                      | Nunca testado                       | `05-testes-ao-vivo.md` registra como fora do teste                                                                    | não testado  |
| Tela de fechamento do mês do rebanho                        | Nunca testado pela tela             | Só a trava no banco tem cenário                                                                                       | não testado  |
| Dezenas de milhares de animais                              | Nunca testado                       | `docs/manual/19-registro-de-testes.md`                                                                                | não testado  |

(\*) O cenário existe e cobre o assunto, mas é anterior aos 14 lotes e não foi repetido em 24/12/2026.

## Limites e pendências

Diferenças entre telas que você pode notar:

- **GMD do Painel e das outras telas** usam regras diferentes. Para decidir, use o de Animais, Lotes ou Pesagens.
- **"Previsão de Abate" da ficha** usa o ganho da primeira à última pesagem. A lista de animais usa o ganho recente. As datas podem não bater.
- **"Custo / @ Produzida" da ficha** usa 50% de rendimento fixo. O do lote usa o rendimento configurado.
- **Exportação de Animais**: as arrobas saem com 50% de rendimento fixo, mesmo que a tela use outro.
- **Animal sem raça** aparece como "Sem raça" no cartão. Preencha a raça: ela muda a meta de abate, o rendimento e a previsão de parto.
- Os textos que falam em "21 dias" não mudam se o intervalo for alterado em Configurações.

Outros limites:

- Estornar um manejo de pasto não devolve a situação anterior do pasto.
- Estornar troca de lote não devolve o pasto.
- Reforma concluída não pode ser desfeita.
- Animal excluído não tem botão para voltar.
- Trocar de fazenda só por romaneio de Transferência.
- Leitura de balança e brinco reais ainda não foi testada.
- A "Declaração de rebanho" não foi comparada com o modelo de nenhum estado.
- O pasto tem limite de 500 áreas carregadas por vez na tela.

## Dúvidas comuns

**O GMD não aparece. Por quê?**
Faltam duas pesagens com pelo menos 21 dias entre elas, dentro de 120 dias.

**Cadastrei 200 animais e a evolução mostra 200 nascimentos.**
São animais que a fazenda já tinha. Em **Rebanho > "Painel"**, aba "Evolução", use "Marcar como saldo de implantação".

**Comprei gado e ele não aparece na lista.**
Enquanto não chegar, ele fica na aba "A chegar". Confirme a chegada em "Compras & Entrada".

**Posso reaproveitar o brinco de um boi vendido?**
Sim. O número fica livre quando o animal sai do rebanho. O chip eletrônico não pode ser reaproveitado.

**Por que não consigo mudar o animal de lote?**
Veja se ele está em quarentena, se o lote está cheio, se o lote aceita o sexo, se exige brinco eletrônico e se é da mesma fazenda.

**Minha novilha pesa 450 kg e continua novilha.**
Certo. Fêmea vira vaca quando pare ou passa de 36 meses. Se ela já pariu antes, marque "Já pariu antes de entrar no sistema".

**Lancei a adubação e não consigo pôr gado no pasto.**
O pasto está em carência. O cartão mostra quantos dias faltam. Se o prazo foi digitado errado, estorne o manejo e lance de novo.

**A vaca morreu mês passado e o mês está fechado.**
Peça para reabrir o mês em **Configurações > Rebanho > "Fechamento do Rebanho"**, lance a morte e feche de novo.

**A margem do boi vendido deu 100%.**
Ele foi cadastrado sem valor de origem. Informe o "Valor do animal na implantação" ou o valor de compra na ficha.

**Vendi os animais. Devo dar baixa?**
Não. A venda sai por "Embarques & Romaneios". A baixa é para morte, consumo na fazenda, roubo e doação.
