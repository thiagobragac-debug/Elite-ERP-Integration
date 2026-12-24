# Administração

## O que faz

Define quem entra no sistema, o que cada pessoa pode ver e fazer, quais empresas e fazendas existem, quais valores precisam de aprovação e quais regras valem para os outros módulos. Também guarda o registro do que foi alterado, fecha o mês, entrega o arquivo ao contador e libera a leitura dos dados por outros sistemas.

| Menu > tela                             | Endereço                     | Para que serve                                                        |
| --------------------------------------- | ---------------------------- | --------------------------------------------------------------------- |
| **Administração > Painel**              | `/admin/intelligence`        | Resumo de acessos, checklist de segurança e alertas                   |
| **Administração > Aprovações**          | `/aprovacoes`                | Fila do que espera decisão e regras de aprovação                      |
| **Administração > Usuários**            | `/admin/usuarios`            | Pessoas, perfis de acesso e regras de segurança                       |
| **Administração > Empresas & Fazendas** | `/admin/config`              | Cadastro das empresas e das fazendas                                  |
| **Administração > Configurações**       | `/admin/configuracoes`       | Regras de cada módulo, categorias, importação e fechamento de mês     |
| **Administração > Configuração fiscal** | `/admin/configuracao-fiscal` | Regime, Funrural, SENAR, LCDPR e adiantamentos                        |
| **Administração > Assinatura & Planos** | `/admin/assinatura`          | Plano, faturas e exportação de todos os dados (detalhes no manual 17) |
| **Administração > Integrações**         | `/admin/integracoes`         | Chaves para outros sistemas lerem seus dados                          |
| **Administração > Contabilidade**       | `/admin/contabilidade`       | Arquivo de lançamentos para o contador                                |
| **Administração > Logs de Auditoria**   | `/admin/auditoria`           | Quem criou, alterou ou excluiu o quê                                  |
| **Meu Perfil**                          | `/admin/perfil`              | Seus dados, senha, verificação em duas etapas e aparelhos conectados  |

**Quem tem acesso:**

- O administrador vê e faz tudo na própria empresa.
- As outras pessoas dependem do perfil. A Administração tem quatro permissões separadas: usuários e perfis; empresas, fazendas e configurações; assinatura e faturas; auditoria.
- **Contabilidade** exige também permissão no Financeiro.
- **Aprovações** abre para quem pode aprovar em algum módulo, mesmo sem acesso ao resto da Administração.
- **Meu Perfil** é de todos os usuários.

## Antes de começar

Faça nesta ordem:

1. Cadastre a empresa principal e as fazendas em **Empresas & Fazendas**.
2. Revise os perfis prontos em **Usuários**, aba "Perfis de Acesso".
3. Cadastre os cargos em **Configurações**, aba "Cargos Corporativos", se for usar aprovação por cargo.
4. Convide as pessoas.
5. Tenha pelo menos **dois administradores**. Se só houver um e ele perder o acesso, ninguém da empresa consegue recuperá-lo por aqui.
6. Preencha a **Configuração fiscal** junto com o contador, antes da primeira compra.
7. Crie as regras de aprovação antes de liberar o lançamento de compras e contas para a equipe.

## Como usar

### Ler o painel da Administração

Abra **Administração > Painel**.

1. Os cartões mostram os números gerais. "Atualizar dashboard" busca de novo.
2. "Engajamento & Acessos" mostra os acessos das últimas 24 horas.
3. "Checklist de Segurança" traz sete itens: verificação em duas etapas, senha forte, bloqueio por tentativas erradas, saída por inatividade, sessão única, perfis com acesso total e fechamento contábil. Clique em um item para abrir a tela onde ele se resolve.
4. O bloco de detecções lista exclusões e erros recentes do registro de auditoria.

O checklist aponta o que merece atenção. Ele não dá nota e não muda nada sozinho.

### Convidar uma pessoa

Abra **Administração > Usuários**, aba "Usuários".

1. Clique em "Adicionar usuário".
2. Em "Dados Pessoais", informe "Nome Completo" e "E-mail Profissional".
3. Em "Tipo de acesso", escolha:
   - "Por perfil (só o que o perfil permite)": o normal para a equipe;
   - "Administrador (acesso total)": só para quem responde pela empresa.
4. Escolha o "Perfil de Acesso" e, se usar, o "Cargo / Função".
5. Em "Fazendas Permitidas (Acesso Restrito)", marque as fazendas que a pessoa pode ver. **Sem marcar nenhuma, ela vê todas.**
6. Deixe "Conta Ativa" e clique em "Enviar Convite".

**O que acontece:** quem ainda não usa o Tauze recebe um e-mail para criar a senha. Quem já usa em outra empresa vê o convite ao entrar e precisa aceitar.

**O que o sistema recusa:**

| Recusa                                                                    | Por quê                                                     |
| ------------------------------------------------------------------------- | ----------------------------------------------------------- |
| "Limite de N usuários atingido no seu Plano..."                           | As vagas do plano acabaram. Inative alguém ou mude de plano |
| "Apenas um administrador pode convidar outro administrador."              | Evita que alguém dê poder total sem ter                     |
| "Você não pode atribuir um perfil com permissões que você mesmo não tem." | Quem não é administrador só concede o que também tem        |
| "Você só pode dar acesso às fazendas que você também acessa."             | Mesma regra, para fazendas                                  |
| "Esta pessoa já faz parte desta organização."                             | O e-mail já está na lista                                   |

Se o e-mail não chegou, use "Reenviar convite" na linha da pessoa.

### Mudar, bloquear ou remover uma pessoa

1. Na lista, clique em "Editar".
2. Mude perfil, cargo ou fazendas e salve. Peça para a pessoa sair e entrar de novo, para a tela dela acompanhar.
3. Para bloquear sem apagar, troque o status para "Conta Bloqueada". O bloqueio vale só nesta empresa: se a pessoa trabalha em outra, continua entrando lá. Quem está bloqueado não ocupa vaga do plano.
4. Para remover, use "Excluir". O que a pessoa lançou continua no histórico, com o nome dela.

**Regras fixas:**

- Ninguém muda o próprio tipo de acesso, perfil, cargo ou fazendas. Peça a outro administrador.
- O último administrador ativo não pode ser removido, bloqueado nem rebaixado.
- Só administrador remove administrador.
- Se esta era a única empresa da pessoa, o login dela também é apagado.
- Reativar alguém além do limite do plano é recusado.

"Logs" mostra as 20 últimas ações da pessoa. "Redefinir verificação em duas etapas" serve para quem perdeu o celular e os códigos: ela volta a entrar só com a senha e pode ativar de novo. Você não pode redefinir a sua própria.

### Criar ou ajustar um perfil

Abra a aba "Perfis de Acesso" e clique em "Criar perfil".

1. Escolha um modelo e ajuste, ou use "Começar do Zero".
2. Preencha "Nome do Perfil" e "Descrição".
3. Marque a matriz. Cada linha é um módulo e cada coluna uma ação:
   - **Visualizar:** abre a tela;
   - **Criar/Editar:** lança e corrige;
   - **Aprovar:** decide na fila de aprovações e passa dos limites de operação;
   - **Excluir:** apaga ou desfaz onde a tela permite.
4. Clique em "Salvar Regras do Perfil".

Marcar qualquer ação marca "Visualizar" junto. Desmarcar "Visualizar" tira todas.

**Modelos prontos:**

| Modelo                                                             | Resumo                                                            |
| ------------------------------------------------------------------ | ----------------------------------------------------------------- |
| Proprietário / Diretor                                             | Vê e decide tudo                                                  |
| Gerente da Fazenda                                                 | Opera tudo; no financeiro, só lança                               |
| Capataz / Vaqueiro (campo)                                         | Rebanho e pasto; não vê financeiro, compras, romaneios nem fretes |
| Veterinário / Responsável Técnico                                  | Sanidade, reprodução e o que apoia essas telas                    |
| Comprador (suprimentos)                                            | Compras e estoque                                                 |
| Financeiro (contas e baixas)                                       | Contas, baixas e assinatura                                       |
| Contador (somente leitura fiscal)                                  | Só consulta                                                       |
| Auditor / Certificadora (somente leitura)                          | Só consulta                                                       |
| Diretor Financeiro (CFO), Operador / Lançador, Administrador Total | Outros modelos para partir e ajustar                              |

**Detalhes que mudam o resultado:**

- Em **Bovinocultura & Lotes**, "+ Personalizar por tela" abre uma linha para cada tela: Animais, Lotes, Pastos, Pesagem & GMD, Nutrição, Sanidade, Reprodução, Confinamento, Embarques & Romaneios e outras. A regra da tela vale mais que a do módulo. Tela sem nenhuma marca fica fechada.
- "Financeiro: baixar títulos" e "Financeiro: estornar e ajustar saldo" separam quem lança de quem paga. Sem marcar nada nelas, seguem a linha "Gestão Financeira".
- "Estoque: só requisitar materiais" deixa pedir sem dar acesso ao estoque.
- "Ver todas as fazendas juntas" libera a visão somada. Só vale para quem não tem fazendas marcadas no cadastro.

Mudar um perfil muda o acesso de todas as pessoas que o usam. Perfil em uso não pode ser excluído: troque o perfil dessas pessoas antes.

### Definir as regras de segurança

Aba "Segurança de Acesso", visível só para administrador.

| Regra                                                                              | O que faz                                                                   |
| ---------------------------------------------------------------------------------- | --------------------------------------------------------------------------- |
| "Mínimo de 8 caracteres", "Exigir Caracteres Especiais", "Exigir Letras e Números" | Valem para as próximas senhas criadas ou trocadas                           |
| "Inatividade (30 min)"                                                             | Pergunta se a pessoa ainda está ali e encerra a sessão se ela não responder |
| "Acesso Multi-dispositivo"                                                         | Desligado, cada pessoa fica com uma sessão por vez                          |
| "Exigir verificação em duas etapas dos administradores"                            | Administrador sem a verificação precisa ativar para entrar                  |
| "Bloquear por 10 min após 5 senhas erradas"                                        | Segura tentativas seguidas de senha                                         |
| "Modo de manutenção"                                                               | Fecha o sistema para quem não é administrador                               |

Desligue o modo de manutenção ao terminar. Enquanto ele estiver ligado, a equipe não trabalha.

### Cadastrar a empresa

Abra **Administração > Empresas & Fazendas**, aba "Empresas (Matriz/Filial)", e clique em "Adicionar empresa".

1. Escolha "CNPJ (Pessoa Jurídica)" ou "CPF (Pessoa Física / Produtor Rural)".
2. Digite o documento. Com CNPJ, a lupa busca razão social, endereço e situação. Se não achar, preencha à mão.
3. Informe a razão social ou o nome e o endereço. A lupa do CEP completa rua, bairro e cidade.
4. Escolha o tipo: matriz, filial ou parceiro.
5. Com CNPJ, abra "Sócio / Responsável Legal": o LCDPR é declarado em nome da pessoa física.
6. Na matriz, abra "Contador Responsável" e informe nome, CPF, CRC, e-mail e telefone. Vão para o arquivo do LCDPR de todas as filiais.
7. Clique em "Salvar Empresa".

Se aparecer "Atenção: Nenhuma Empresa Matriz Detectada", clique em "Sincronizar com a organização" para criar a matriz com os dados da conta, ou em "Criar matriz manual".

### Cadastrar uma fazenda

Aba "Fazendas & Unidades", botão "Nova fazenda".

1. **Obrigatórios:** "Nome da Fazenda / Unidade" e "Área Total (ha)".
2. Ligue à "Empresa Responsável".
3. Preencha "Inscrição Estadual (IE)" e "NIRF". O NIRF é obrigatório para quem entrega o LCDPR.
4. Preencha o "Cadastro Ambiental (CAR)" e a "Situação Ambiental (IBAMA)", se tiver.
5. Quem entrega LCDPR abre "Dados para o LCDPR (opcional)": tipo de exploração, participação do declarante, CAEPF e endereço do imóvel.
6. Em "Área Útil / Produtiva (ha)", informe o que é usado. A tela mostra o aproveitamento.
7. Informe município e UF em "Localização Padrão IBGE".
8. Em "Configurações Operacionais & Logística", informe o peso mínimo de abate e quantas cabeças cabem em cada tipo de caminhão. Os embarques usam esses números.
9. Clique em "Salvar Fazenda".

**O sistema recusa:** área útil maior que a total, CAEPF com número de dígitos errado, CEP errado, código do IBGE que não confere, participação fora de 0 a 100% e número do endereço com mais de 6 caracteres.

O plano limita o número de fazendas.

### Excluir uma empresa ou fazenda

1. Clique em "Excluir" no cartão ou na linha.
2. O sistema confere o que está ligado a ela. Havendo registros, recusa e mostra quantos: "Esta fazenda tem 320 animais, 4 pastos e 2 contas bancárias. Transfira ou exclua esses registros antes."
3. Sem nada ligado, pede confirmação. **A exclusão não pode ser desfeita.**

A empresa matriz não pode ser excluída pela tela do cliente.

### Aprovar ou recusar

Abra **Aprovações**, aba "Fila de Pendências".

1. Cada item mostra o que é, o valor, quem pediu, a etapa, o aprovador e o prazo.
2. Clique em "Aprovar", ou em "Rejeitar" e escreva o motivo.
3. Se a regra tem mais de uma etapa, o item segue para a próxima pessoa.

**Regras do servidor, que a tela não contorna:**

- Quem lançou não aprova, nem sendo administrador, a menos que a regra permita.
- A mesma pessoa não aprova duas etapas do mesmo item.
- Mudar valor ou favorecido depois da aprovação faz o item voltar para a fila.
- Quem alterou o item não aprova a própria alteração.
- Enquanto não estiver aprovado, a conta não pode ser paga, nem em parte, nem com adiantamento.

**Para voltar atrás:** use "Reverter Decisão" e informe o motivo. Quem lançou não reverte. O que já foi pago ou recebido não volta por aqui: desfaça primeiro no módulo de origem.

### Criar uma regra de aprovação

Aba "Regras de Aprovação".

1. Clique em "Nova regra", ou em "Aplicar um modelo" para compras.
2. Escolha "Contas a Pagar" ou "Pedidos de Compra".
3. Informe a faixa de valor. Deixe o fim em branco para "sem limite".
4. Escolha de 1 a 3 níveis e, em cada um, o cargo ou a pessoa e o prazo em horas.
5. Decida se quem lança também pode aprovar. Só ligue em equipe muito pequena.
6. Salve.

**Uma faixa por regra.** Para duas faixas, crie duas regras.

**O que acontece no atraso:** nada é aprovado sozinho. A fila mostra "atrasado há ...h" e, depois do prazo, um administrador pode assumir a etapa. A decisão fica registrada como assumida pela administração.

**Modelos de compra:**

| Modelo            | Quem aprova                                       |
| ----------------- | ------------------------------------------------- |
| "Fazenda pequena" | A partir de R$ 5.000, o dono                      |
| "Fazenda média"   | De R$ 5.000 a R$ 20.000, o gerente; acima, o dono |

A regra "Contas a Pagar" também vale para adiantamento a fornecedor. Alçada de contratos fica em Vendas.

### Definir limites de operação

Na mesma aba, três limites completam as regras. Em branco, não há limite.

| Limite                  | O que faz                                                                      |
| ----------------------- | ------------------------------------------------------------------------------ |
| "Compra sem pedido"     | Nota de entrada sem pedido acima do valor só é lançada por quem aprova compras |
| "Baixa até (animais)"   | Soma as baixas da pessoa nas últimas 24 horas. Acima, só quem pode aprovar     |
| "Cancelar venda até R$" | Acima do valor, só quem pode aprovar cancela                                   |

O limite de animais aceita só número inteiro.

### Consultar a auditoria

Abra **Administração > Logs de Auditoria**.

1. A aba "Alterações" lista o que foi criado, alterado ou excluído, 25 por página.
2. Filtre pelo tipo de evento ou use "Filtros Avançados": severidade, módulo, usuário e período.
3. Clique em uma linha para abrir o "Dossiê de Auditoria", com o antes e o depois.
4. "Abrir no módulo" leva ao registro.
5. A aba "Acessos do suporte" mostra quando a equipe do Tauze entrou na sua conta, por qual motivo e até quando.

A auditoria não pode ser editada nem apagada pela tela. Quem tem acesso só a algumas fazendas vê só a auditoria delas.

### Ajustar as Configurações

Abra **Administração > Configurações**. Escolha o módulo à esquerda e a aba no alto.

| Módulo                  | Abas                                                                                                                                       | Para que serve                                                                           |
| ----------------------- | ------------------------------------------------------------------------------------------------------------------------------------------ | ---------------------------------------------------------------------------------------- |
| "Geral & Sistema"       | "Parâmetros", "Cargos Corporativos", "Políticas", "Certificados Fiscais", "Metas do painel", "Indicadores do painel", "Importar planilhas" | Aparência, alertas do menu, bloqueio de embarque em carência, meta de GMD, painel padrão |
| "Bovinocultura"         | "Parâmetros Zootécnicos", "Fechamento do Rebanho", "Categorias de Animais", "Raças"                                                        | Regras de GMD, reprodução, custo, seca e cocho                                           |
| "Estoque"               | "Categorias de Insumo", "Unidades de Medida", "Tabela de NCMs", "Parâmetros do Estoque"                                                    | Saldo negativo, vencido, inventário, tolerâncias                                         |
| "Financeiro"            | "Categorias Financeiras", "Períodos Contábeis"                                                                                             | Categorias e fechamento do mês                                                           |
| "Compras & Suprimentos" | "Tipos de Fornecedor"                                                                                                                      | Classificação                                                                            |
| "Máquina & Frota"       | "Categorias de Máquina"                                                                                                                    | Classificação                                                                            |
| "Comercial & Parceiros" | "Tipos de Parceiro"                                                                                                                        | Classificação                                                                            |

Cada aba salva só o que é dela. Lembre de clicar em "Salvar alterações" ou "Salvar parâmetros".

**Parâmetros zootécnicos mais usados:**

| Parâmetro                              | Padrão | Faixa aceita |
| -------------------------------------- | ------ | ------------ |
| Rendimento Padrão (%)                  | 52     | 40 a 65      |
| Janela do GMD (dias)                   | 120    | 30 a 365     |
| Intervalo mínimo entre pesagens (dias) | 21     | 1 a 60       |
| Quebra de jejum (%)                    | 4      | 0 a 15       |
| Dias mínimos pós-parto                 | 30     | 0 a 120      |
| Idade mínima da novilha (meses)        | 14     | 0 a 48       |
| Capacidade na seca (% das águas)       | 60     | 20 a 100     |
| Despesa de venda (% do preço da @)     | 1,5    | 0 a 100      |

Esses parâmetros valem para a empresa toda. Mudar o rendimento não refaz ciclos de confinamento já encerrados.

**Parâmetros do estoque:** todos são explicados na própria tela. Os que mais mudam a rotina são "Permitir saldo negativo", "Permitir consumo de lote vencido", "Inventário: aprovar só acima de (R$)", "Entrada retroativa sem aprovador (dias)" e "Transferência entre fazendas com recebimento".

**Categorias:** crie, edite ou desative. Categoria em uso não pode ser excluída: desative. As marcadas "Sistema" não podem ser excluídas nem desativadas. Na categoria financeira, "Dividir no custo do rebanho" espalha a conta sem lote entre os animais da fazenda no mês. Use para salário, energia e arrendamento. Não use para ração, gado, combustível ou compra de máquina.

### Guardar o certificado digital

Em **Configurações**, aba "Certificados Fiscais", clique em "Novo certificado".

1. Escolha a fazenda ou empresa.
2. Envie o arquivo A1 (.pfx ou .p12) e digite a senha.
3. Clique em "SALVAR CERTIFICADO".

A validade e o titular são lidos do próprio arquivo. Senha errada, arquivo que não é certificado e certificado vencido são recusados antes do envio. Para trocar a senha, envie o arquivo de novo.

### Importar planilhas

Em **Configurações**, aba "Importar planilhas".

1. Em "O que importar", escolha: "Clientes e fornecedores", "Produtos e insumos", "Pastos", "Contas a pagar em aberto" ou "Contas a receber em aberto".
2. Para pastos e contas, escolha a "Fazenda de destino".
3. Clique em "Baixar modelo", preencha e envie em "Escolher planilha" (.csv ou .xlsx, até 5.000 linhas).
4. Confira a prévia. As linhas com erro aparecem primeiro, com o motivo.
5. Clique em "Importar". Só entram as linhas prontas.
6. Baixe o "Relatório de erros", corrija e envie só o que faltou.

**Para desfazer:** em "Últimas importações", clique em "Desfazer". O que já foi usado, como um título baixado, é mantido.

Clientes e fornecedores repetidos não entram. Produtos entram sem saldo: lance o saldo em Estoque. Fornecedor, cliente e categoria dos títulos precisam já existir. Animais têm importação própria, no módulo Rebanho.

### Preencher a configuração fiscal

Abra **Administração > Configuração fiscal**. Faça isto com o contador.

1. "Perfil da empresa": tipo de pessoa, regime e se escritura o LCDPR.
2. "Categorias das compras (Financeiro)": em qual categoria cai a conta de cada nota.
3. "Funrural, RAT e SENAR": se retém na compra, as alíquotas e o dia de vencimento da guia.
4. "Adiantamentos de clientes e fornecedores": como entram no LCDPR.
5. "LCDPR: decisões do contador": valor lançado, barter, Funrural retido pelo comprador e parcela de financiamento.
6. Clique em "Salvar configuração".

O sistema não inventa alíquota. O que ficar em branco é pedido no lançamento. A exceção é a compra de gado, que traz um padrão provisório de 1,3% de INSS + RAT e 0,2% de SENAR: **confirme com o contador**.

Recusas: alíquota fora de 0 a 100, retenção na compra de gado fora de 0 a 5%, dia de vencimento fora de 1 a 28 e e-mail do contador inválido.

### Fechar o mês contábil

Em **Configurações**, módulo "Financeiro", aba "Períodos Contábeis".

1. Escolha o "Ano Base".
2. Na linha do mês, clique em "Fechar".
3. Leia o aviso. Ele conta o que ficou pendente: contas em aberto, extrato sem conciliar e notas sem título. Isso informa, mas não impede.
4. Confirme em "Sim, fechar o mês".

**O que trava:** criar, alterar ou excluir lançamento financeiro e de estoque daquele mês, e também mudar compra, venda ou morte de animal que altere o resultado. Animal nascido na fazenda, sem valor de compra, não altera o resultado e segue livre.

**"Bloqueio Automático":** informe uma data e o mês trava sozinho a partir dela. O status aparece como "BLOQUEADO".

**Para corrigir:** clique em "Reabrir" e escreva o motivo, com pelo menos 10 letras. Fica registrado quem reabriu, quando e por quê. Mês com bloqueio automático é liberado sem pedir motivo, porque a tela só apaga a data.

### Fechar o rebanho do mês

Módulo "Bovinocultura", aba "Fechamento do Rebanho".

1. Escolha o ano e a fazenda, ou "Todas as fazendas".
2. Clique em "Fechar". Só vale para mês que já terminou.

**O que trava:** pesagens, manejos sanitários e eventos reprodutivos do mês.

**O sistema recusa** se houver animal fora do rebanho sem data de saída, ou se o saldo inicial mais entradas menos saídas não bater com o saldo final.

Para corrigir, use "Reabrir" com um motivo de pelo menos 5 letras. Se um dos fechamentos está feito e o outro não, a tela avisa.

### Gerar o arquivo do contador

Abra **Administração > Contabilidade**.

1. Escolha o "Regime":
   - "Competência": data de emissão e valor do título;
   - "Caixa": cada pagamento ou recebimento na data em que o dinheiro se moveu, inclusive parciais e adiantamentos.
2. Informe "De" e "Até".
3. Clique em "Baixar CSV".

Títulos cancelados ficam fora. Se alguma leitura falhar, nenhum arquivo é gerado, para não sair pela metade.

### Ligar outro sistema

Abra **Administração > Integrações**.

1. Dê um nome à chave, como "Planilha do contador", e clique em "Criar chave".
2. **Copie na hora.** A chave não aparece de novo.
3. Entregue a chave só a quem vai usar. Ela lê os dados como uma senha.
4. Quando não precisar mais, clique em "Revogar". O acesso cai na hora.

A chave só lê: animais, pesagens, contas a pagar e contas a receber. Limites: 120 chamadas por minuto, 500 linhas por chamada e 10 chaves ativas. Conta suspensa não responde.

Quem cria a chave precisa ter acesso a todas as fazendas, e a chave só alcança o que o perfil dessa pessoa lê.

### Baixar todos os dados da empresa

Em **Administração > Assinatura & Planos**, abra "Cancelar, exportar e encerrar a conta" e clique em "Exportar todos os meus dados".

- Sai um arquivo ZIP com uma planilha para cada cadastro e lançamento, de todas as fazendas.
- Só administrador pode baixar.
- O link vale 24 horas. Para gerar outro, espere 5 minutos.
- Funciona com teste vencido e com assinatura cancelada.

### Cuidar do próprio acesso

Abra **Meu Perfil**.

- "Dados Pessoais": nome e telefone. O e-mail não muda por aqui.
- "Preferências": tema escuro e "Compartilhar dados de uso". Valem só no navegador em uso.
- "Segurança":
  - "Trocar senha" pede a senha atual e desconecta os outros aparelhos;
  - "Verificação em duas etapas" ativa, desativa e gera códigos de recuperação;
  - "Onde você está conectado" lista os aparelhos e tem "Encerrar as outras sessões";
  - "Suas últimas ações" mostra os 20 registros mais recentes;
  - "Meus dados (LGPD)" tem "Baixar meus dados" e "Excluir minha conta". O único administrador não consegue excluir a própria conta.

## Regras de cálculo

### Qual regra de aprovação vale

O valor do documento é comparado com a faixa da regra. No pedido de compra, o **frete entra na soma**. Parcelas do mesmo documento contam juntas.

Exemplo: regra a partir de R$ 5.000. Pedido de R$ 4.700 em itens mais R$ 400 de frete soma R$ 5.100 e vai para aprovação. Três parcelas de R$ 2.000 somam R$ 6.000 e também vão.

### Limite de baixa de animais

Soma o que a mesma pessoa baixou nas últimas 24 horas.

Exemplo: limite de 10. Já baixou 7 e tenta baixar 5. O total seria 12, então só quem pode aprovar conclui.

### Aproveitamento da fazenda

Área útil dividida pela área total, vezes 100. Exemplo: 800 ha de 1.000 ha = 80,0%.

### Evolução do rebanho no fechamento

Saldo inicial + nascimentos + compras + implantação - mortes - vendas = saldo final.

Exemplo: 500 + 20 + 30 + 0 - 2 - 48 = 500 cabeças. Se o sistema contar outro número no fim do mês, o fechamento é recusado.

### Competência e caixa no arquivo do contador

Conta de R$ 1.000 emitida em 10 de março e paga em duas vezes, R$ 400 em abril e R$ 600 em maio.

- Competência: uma linha de R$ 1.000 em março.
- Caixa: R$ 400 em abril e R$ 600 em maio.

## O que este módulo envia e recebe de outros

| Ação                                       | Módulo que muda                                | O que muda                                     | Como desfazer                                         |
| ------------------------------------------ | ---------------------------------------------- | ---------------------------------------------- | ----------------------------------------------------- |
| Mudar perfil ou fazendas de alguém         | Todos                                          | Telas, botões e registros que a pessoa vê      | Editar de novo                                        |
| Criar regra de aprovação                   | Compras e Financeiro                           | Pedido e conta esperam decisão                 | Desativar a regra                                     |
| Aprovar                                    | Compras e Financeiro                           | Libera o pedido ou o pagamento                 | "Reverter Decisão", se ainda não foi pago ou recebido |
| Rejeitar                                   | Compras e Financeiro                           | Cancela o pedido ou trava o pagamento da conta | "Reverter Decisão"                                    |
| Definir limite de baixa ou de cancelamento | Rebanho e Embarques                            | Acima do limite, exige quem aprova             | Deixar em branco                                      |
| Fechar o mês contábil                      | Financeiro, Estoque, Compras, Vendas e Rebanho | Recusa mudança que altere o mês                | Reabrir com motivo                                    |
| Fechar o rebanho                           | Pesagem, Sanidade e Reprodução                 | Recusa lançamento no mês                       | Reabrir com motivo                                    |
| Mudar parâmetro zootécnico                 | Rebanho, Confinamento, Pastos e Mercado        | GMD, arrobas, lotação, alertas e custos        | Voltar o valor                                        |
| Mudar parâmetro da frota                   | Máquinas                                       | Checklist, CNH e leitura do painel             | Voltar o valor                                        |
| Configuração fiscal                        | Compras, Embarques e LCDPR                     | Retenções, categorias e forma de lançar        | Mudar de novo; notas já lançadas não mudam            |
| Marcar "Dividir no custo do rebanho"       | Financeiro e Rebanho                           | A conta entra no custo dos animais             | Desmarcar                                             |
| Importar planilha                          | Parceiros, Estoque, Pastos ou Financeiro       | Cria os cadastros ou títulos                   | "Desfazer" em "Últimas importações"                   |
| Dados da empresa e da fazenda              | LCDPR                                          | Cabeçalho, imóvel, sócio e contador do arquivo | Corrigir o cadastro e gerar de novo                   |

**Recebe:** pedidos, contas e adiantamentos que entram na fila; o registro de alterações de todos os módulos; o plano contratado, que define quantos usuários e fazendas cabem.

## O que foi testado

Os testes automáticos conferem regras isoladas. Os cenários de banco simulam a operação no servidor e desfazem tudo no fim. O plano de implementação registra que os 21 cenários da lista passaram depois de aplicar as mudanças no banco real, em 24/12/2026; ele não diz quais são. Este manual leu os arquivos, mas não rodou nenhum.

| Assunto                                                                                    | Como foi conferido                                            | Onde está a prova                                                                                                        | Situação                                   |
| ------------------------------------------------------------------------------------------ | ------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------ | ------------------------------------------ |
| Permissão por tela, só leitura, gravar sem excluir                                         | Teste automático                                              | `src/hooks/usePermissions.test.ts`                                                                                       | Testado                                    |
| Quem pode ver todas as fazendas juntas                                                     | Teste automático                                              | `src/utils/farmAccess.test.ts`                                                                                           | Testado                                    |
| Pessoa limitada só concede o que tem; fazendas respeitadas; auditoria por fazenda          | Cenário de banco                                              | `supabase/tests/cenario_lote14_acesso_limitado.sql`                                                                      | Testado                                    |
| Várias empresas, segundo administrador, último administrador protegido, remover e inativar | Cenário de banco                                              | `supabase/tests/cenario_pct07_conta_e_acesso.sql`                                                                        | Testado                                    |
| Desligar pessoa com histórico sem apagar o histórico                                       | Cenário de banco                                              | `supabase/tests/cenario_lote4_cobranca_limites_acesso.sql`                                                               | Testado                                    |
| Vagas do plano, convite aceito, reativar além do limite                                    | Cenário de banco                                              | `supabase/tests/cenario_lote14_p2_por_modulo.sql`                                                                        | Testado                                    |
| Perfis padrão criados em empresa nova                                                      | Cenário de banco                                              | `supabase/tests/cenario_perfis_padrao_pct30.sql`                                                                         | Testado                                    |
| Aprovação em etapas, quem lança não aprova, cargo, reversão                                | Cenário de banco                                              | `supabase/tests/cenario_pct06_alcadas.sql`                                                                               | Testado                                    |
| Administração assume etapa vencida; limite da nota pelos itens                             | Cenário de banco                                              | `supabase/tests/cenario_pct06c_limites.sql`                                                                              | Testado                                    |
| Conta pendente não paga em parte; parcelas somadas                                         | Cenário de banco                                              | `supabase/tests/cenario_lote1_transferencia_e_alcada.sql`                                                                | Testado                                    |
| Adiantamento a fornecedor passa pela aprovação                                             | Cenário de banco                                              | `supabase/tests/cenario_lote8_adiantamento_alcada.sql`                                                                   | Testado                                    |
| Faixas dos modelos de aprovação                                                            | Teste automático                                              | `src/pages/Admin/components/AlcadaModelos.test.ts`                                                                       | Testado                                    |
| Leitura do número digitado nos limites de operação                                         | Teste automático                                              | `src/utils/limitesOperacao.test.ts`                                                                                      | Testado                                    |
| Limite de baixa de animais e de cancelamento barrando no servidor                          | Nenhum cenário encontrado                                     |                                                                                                                          | Não testado                                |
| Mês fechado não muda resultado, banco nem estoque                                          | Cenário de banco e rodada de 39 operações registrada no plano | `supabase/tests/cenario_lote8_mes_fechado.sql`                                                                           | Testado                                    |
| Fechar, reabrir com motivo e resumo de pendências                                          | Cenário de banco e teste automático                           | `supabase/tests/cenario_periodo_contabil_reabertura.sql`, `src/utils/periodoContabil.test.ts`                            | Testado                                    |
| Bloqueio automático por data                                                               | Nenhuma prova aberta                                          |                                                                                                                          | Não testado                                |
| Fechar o rebanho e recusa por falta de data de saída                                       | Cenário de banco                                              | `supabase/tests/cenario_pct20_ciclo_animal.sql`, `supabase/tests/cenario_pct38_integracoes.sql`                          | Testado                                    |
| Exclusão de fazenda recusada com registros ligados                                         | Cenário de banco e teste automático                           | `supabase/tests/cenario_pct37.sql`, `src/pages/Admin/dependentesExclusao.test.ts`                                        | Testado                                    |
| Exclusão de empresa (matriz ou filial)                                                     | Nenhum cenário encontrado                                     |                                                                                                                          | Não testado                                |
| Chave de integração: criar, revogar, segredo escondido                                     | Cenário de banco                                              | `supabase/tests/cenario_pct37.sql`, `supabase/tests/cenario_lote14_acesso_limitado.sql`                                  | Testado                                    |
| Leitura dos dados pela chave, limite por minuto                                            | Nenhuma prova aberta                                          |                                                                                                                          | Não testado                                |
| Auditoria não aceita inclusão nem exclusão direta                                          | Cenário de banco                                              | `supabase/tests/cenario_pct37.sql`                                                                                       | Testado                                    |
| Lista da auditoria e filtros                                                               | Teste automático                                              | `src/pages/Admin/components/AuditLog/useAuditLogs.test.ts`, `src/pages/Admin/components/AuditLog/AuditTimeline.test.tsx` | Testado                                    |
| Exportar a auditoria (CSV, Excel, PDF)                                                     | Nenhuma prova aberta                                          |                                                                                                                          | Não testado                                |
| Checklist de segurança do painel                                                           | Teste automático                                              | `src/pages/Admin/hub/checklistAdministracao.test.ts`                                                                     | Testado                                    |
| Regras de senha                                                                            | Teste automático                                              | `src/utils/senha.test.ts`                                                                                                | Testado                                    |
| Certificado: validade, titular, senha errada                                               | Teste automático                                              | `src/utils/certificadoPfx.test.ts`                                                                                       | Testado                                    |
| CAEPF, CEP, código do IBGE, participação                                                   | Teste automático                                              | `src/utils/lcdprCadastro.test.ts`                                                                                        | Testado                                    |
| Validação das planilhas de cadastros e títulos                                             | Teste automático                                              | `src/utils/cadastroImport.test.ts`                                                                                       | Testado                                    |
| Gravar e desfazer a importação no servidor                                                 | Nenhum cenário encontrado                                     |                                                                                                                          | Não testado                                |
| Categorias padrão da configuração fiscal                                                   | Cenário de banco                                              | `supabase/tests/cenario_pct16_competencia.sql`                                                                           | Testado                                    |
| Funrural e SENAR na compra de gado                                                         | Cenário de banco                                              | `supabase/tests/cenario_pct25c_funrural_animais.sql`                                                                     | Testado                                    |
| Arquivo do contador por competência e caixa                                                | Teste automático                                              | `src/utils/contabilidade.test.ts`                                                                                        | Testado                                    |
| Exportação completa: montagem do arquivo                                                   | Teste automático                                              | `src/utils/pendenciasDoCicloDaAssinatura.test.ts`                                                                        | Testado                                    |
| Exportação completa na conta de teste, com recusa para outra empresa                       | Uso na conta de teste                                         | Lote 4 em `docs/analise-2026-12-23/02-PLANO-IMPLEMENTACAO.md`                                                            | Testado antes da restrição a administrador |
| Meu Perfil aberto a todos                                                                  | Teste automático                                              | `src/routes/AdminRoutes.test.tsx`                                                                                        | Testado                                    |
| "Excluir minha conta"                                                                      | Nenhum cenário encontrado                                     |                                                                                                                          | Não testado                                |
| Telas de Usuários, Configurações e Configuração fiscal usadas de ponta a ponta             | Sem registro no levantamento ao vivo                          |                                                                                                                          | Não testado                                |

## Limites e pendências

- **Perfil, "Escopo Territorial":** a escolha entre "Holding (Todas as Fazendas)" e "Unidade (Restrito)" não é gravada. Quem limita as fazendas é o campo "Fazendas Permitidas" no cadastro da pessoa.
- **Regra de aprovação:** o botão "Adicionar" aceita várias faixas, mas só a primeira é gravada. Crie uma regra por faixa.
- **Regra de aprovação:** a opção "Adiantamentos (ainda sem alçada no sistema)" está com o texto antigo. O adiantamento a fornecedor já segue a regra "Contas a Pagar".
- **Cadastro da empresa:** "Inscrição Estadual (IE)" e "CNAE Principal" aparecem no formulário, mas não são gravados. Informe a IE na fazenda.
- **Cadastro da empresa:** na busca pelo CNPJ, se a atividade não vier, o campo de CNAE recebe um texto de exemplo. Confira antes de usar.
- **Lista de usuários:** "Online" e "Offline" mostram conta ativa ou inativa, não quem está conectado agora.
- **Cartões de usuários:** "Acessos Hoje" mostra 0 quando só uma pessoa entrou. Os minigráficos dos cartões não são histórico real.
- **Auditoria:** a exportação leva só a página aberta, com até 25 linhas. Avance as páginas ou use filtros.
- **Auditoria:** no dossiê, datas sem hora, como o vencimento, podem aparecer um dia antes. Confira no módulo.
- **Parâmetros zootécnicos:** os limites de peso e idade por categoria ficam guardados, mas a classificação automática ainda usa os limites padrão do sistema. A própria tela avisa.
- **Em construção:** "Plano de Contas (Em Breve)", "Regras de Cotação (Em Breve)", "Regras Comerciais (Em Breve)" e "Tipos de Manutenção" abrem um aviso e não fazem nada.
- **Mês contábil:** a tela deixa fechar um mês que ainda não terminou. O fechamento do rebanho não deixa.
- **Contador:** as opções de Funrural, financiamento e adiantamento no LCDPR precisam da confirmação do seu contador.
- **E-mail:** o plano registra que alguns avisos por e-mail dependem de um serviço que ainda precisa ser configurado. O convite de usuário usa outro caminho; confira se chegou.

## Dúvidas comuns

**A pessoa não vê um menu. O que confiro?**
Primeiro o plano da empresa, depois o perfil e, por fim, as fazendas marcadas no cadastro dela.

**Marquei uma fazenda e a pessoa ainda vê as outras?**
Peça para ela sair e entrar de novo. Confira também se o tipo não é "Administrador (acesso total)", que vê tudo.

**Sou administrador e não consigo aprovar o que lancei. É erro?**
Não. Quem lança não aprova. Outra pessoa decide, ou a regra precisa permitir.

**Posso mudar meu próprio perfil?**
Não. Outro administrador precisa fazer.

**Fechei o mês e faltou uma nota. E agora?**
Reabra com o motivo, lance e feche de novo. Se o arquivo já foi para o contador, avise.

**O contador precisa de um usuário?**
Pode ter um com o perfil "Contador (somente leitura fiscal)", que ocupa uma vaga do plano. Ou baixe o CSV e envie.

**Perdi a chave de integração. Consigo ver de novo?**
Não. Revogue e crie outra.

**A pessoa saiu da fazenda. Bloqueio ou excluo?**
Os dois liberam a vaga e mantêm o histórico. Bloqueie se ela pode voltar.
