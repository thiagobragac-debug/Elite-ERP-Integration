# Assinatura, site e acesso

## O que faz

Cuida do caminho de quem chega ao Tauze: conhecer o site, criar a conta, cadastrar a primeira fazenda, entrar com segurança, escolher a empresa, contratar um plano, pagar e, se quiser, cancelar e levar os dados embora. Também explica o que acontece quando o teste acaba ou a mensalidade atrasa.

| Onde fica                                   | Endereço                   | Para que serve                                             |
| ------------------------------------------- | -------------------------- | ---------------------------------------------------------- |
| Site público                                | `/`                        | Apresentar o sistema, os planos e receber contato          |
| "Criar conta"                               | `/cadastro`                | Abrir a conta de teste                                     |
| "Entrar no Tauze"                           | `/login`                   | Entrar com e-mail e senha ou com Google                    |
| "Definir a senha"                           | `/definir-senha`           | Criar a senha pelo link do convite ou de "Esqueci a senha" |
| Primeiro acesso                             | `/onboarding`              | Informar os dados da empresa e da primeira fazenda         |
| Verificação em duas etapas                  | `/mfa-enroll`              | Confirmar o código do celular                              |
| "Qual organização você quer abrir?"         | `/escolher-organizacao`    | Escolher a empresa, para quem participa de mais de uma     |
| **Administração > Assinatura & Planos**     | `/admin/assinatura`        | Plano, módulos extras, faturas, cancelamento e exportação  |
| "Termos de Uso" e "Política de Privacidade" | `/termos` e `/privacidade` | Documentos públicos                                        |

**Quem tem acesso:**

- Site, cadastro, login e documentos: qualquer pessoa.
- Assinatura: administrador ou quem tem a permissão de assinatura e faturas. O perfil pronto "Financeiro (contas e baixas)" já tem.
- Encerrar a conta e baixar todos os dados: só administrador.

## Antes de começar

- Para criar a conta: nome, fazenda ou empresa, WhatsApp com DDD, estado, e-mail e senha. Não pede cartão.
- Para pagar: CPF ou CNPJ válido. Para cartão, também celular e endereço de cobrança.
- Para usar a verificação em duas etapas: um aplicativo autenticador no celular, como Google Authenticator, Microsoft Authenticator ou Authy.

## Como usar

### Conhecer o site

1. Abra o endereço principal. Quem já está com a sessão aberta vai direto para o sistema.
2. Use o menu: "Do nascimento ao abate", "Para a sua fazenda", "No curral", "O que vem", "Planos" e "Perguntas".
3. "Teste grátis" abre o cadastro. O botão de cada plano abre o cadastro com aquele plano anotado como interesse.
4. O botão de tema troca entre claro e escuro.

**Cookies:** o aviso só aparece quando há medição de visitas configurada. "Só essenciais" não liga medição nem chat. "Aceitar" liga só no site, nunca dentro do sistema. Para mudar de ideia, use "Preferências de cookies" no rodapé.

### Pedir contato

1. No fim da página, preencha nome, telefone com DDD e e-mail. Os três são obrigatórios.
2. Se quiser, informe fazenda, número de cabeças, sistema de produção, município, estado e um recado.
3. Marque o aceite da Política de Privacidade e clique em "Enviar contato".

Se a internet falhar, o que você escreveu continua na tela e aparece outro caminho, por WhatsApp ou e-mail.

### Criar a conta

Abra `/cadastro`.

1. Preencha "Seu nome", "Fazenda ou empresa", "WhatsApp, com DDD", "Estado", "E-mail" e "Senha". A regra da senha aparece embaixo do campo.
2. Marque que leu e aceita os Termos de Uso e a Política de Privacidade.
3. Clique em "Criar conta", ou em "Criar conta com Google".
4. Se o sistema pedir, abra o link enviado para o seu e-mail. Não chegou? Veja o spam ou use "reenvie o e-mail de confirmação".

**O que grava:** a empresa, a primeira unidade, você como administrador, o teste de 14 dias e a versão dos termos aceita.

**O que recusa:** cadastro sem aceite dos termos, WhatsApp sem DDD, falta do estado, senha fora da regra e e-mail já cadastrado.

### Concluir o primeiro acesso

Esta tela aparece quando a conta ainda não tem empresa. É o caso de quem entrou pelo Google ou confirmou o e-mail antes de ter a empresa criada.

1. "CPF ou CNPJ (opcional)" e telefone. Com CNPJ, o sistema busca a razão social.
2. Razão social ou nome completo e, se tiver, nome fantasia.
3. Nome da primeira fazenda e tamanho em hectares. Se houver mais de uma criação disponível, marque em "O que você cria nesta fazenda?" tudo o que tiver. Hoje só há bovinos, então a pergunta não aparece.
4. Aceite os termos, se ainda não aceitou, e clique em "Concluir Setup".

**Recebeu convite de uma empresa?** Ele aparece no alto desta tela. Clique em "Aceitar" e não preencha o resto, para não criar uma empresa sem querer.

### Seguir os primeiros passos

O bloco "Primeiros passos", no painel de início, traz oito passos. Cada um se marca sozinho quando já existe o dado.

1. "Dê nome à sua fazenda": só conta com nome trocado e área informada.
2. "Cadastre os pastos".
3. "Crie os lotes".
4. "Traga seu rebanho": importar planilha ou cadastrar um a um.
5. "Informe o saldo das contas".
6. "Cadastre o depósito".
7. "Lance o estoque inicial": precisa do depósito.
8. "Convide sua equipe".

O "X" esconde o bloco para **toda a empresa**, não só para você.

### Entrar

1. Abra `/login`, informe e-mail e senha e clique em "Entrar", ou use "Continuar com Google".
2. Se você tinha aberto um link do sistema, volta para aquela página depois de entrar.
3. Quem tem perfil de campo cai direto no Campo. No celular e no tablet, quem pode lançar no Campo também. Os outros vão para o painel. O aparelho lembra a última escolha: "Sistema completo" ou, no computador, "Usar só o Campo neste computador".

**Esqueci a senha:** digite o e-mail, clique em "Esqueci a senha" e abra o link recebido. Escolha a nova senha e clique em "Salvar e entrar". Se aparecer que o link venceu ou já foi usado, peça outro.

**Senha errada várias vezes:** com o bloqueio ligado pela empresa, a entrada fica fechada por alguns minutos. A mensagem diz quanto falta.

**Termos atualizados:** quando a versão muda, o sistema pede a confirmação de novo no próximo acesso. É preciso aceitar para continuar.

### Proteger com a verificação em duas etapas

É opcional. A empresa pode torná-la obrigatória para os administradores.

1. Abra **Meu Perfil**, aba "Segurança", e clique em "Ativar verificação em duas etapas".
2. Leia o QR Code com o aplicativo autenticador. Se não conseguir ler, use "Não consegue ler o QR Code?" e digite o código.
3. Digite os 6 números que o aplicativo mostrar.
4. **Guarde os códigos de recuperação fora do celular.** Cada um libera o acesso uma vez.
5. Clique em "Já guardei os códigos".

No próximo acesso, o sistema pede os 6 números depois da senha.

**Perdi o celular:**

1. Na tela do código, clique em "Perdi o celular ou não tenho o aplicativo".
2. Digite um código de recuperação. A verificação é desligada e você entra.
3. Ative de novo em **Meu Perfil**.
4. Sem os códigos, peça a outro administrador para usar "Redefinir verificação em duas etapas" em **Administração > Usuários**.

Se aparecer "Você não tem códigos de recuperação...", clique em "Gerar agora".

### Escolher ou trocar de empresa

Contador, veterinário e consultor podem participar de várias empresas com o mesmo e-mail.

- A cada novo acesso, o sistema pergunta "Qual organização você quer abrir?".
- Para trocar depois, abra **Meu Perfil**, aba "Segurança", "Minhas organizações" e clique em "Abrir".
- Um convite novo aparece no alto da tela, com "Aceitar" e a opção de recusar. Nada muda até você responder.

Perfil, fazendas e permissões são próprios de cada empresa.

### Sessão aberta e parada

Se a empresa usa a saída por inatividade, depois de um tempo parado aparece "Você ainda está aí?". Clique em "Continuar conectado". Sem resposta, a sessão encerra. São 30 minutos sem clicar, digitar ou rolar a tela, e o aviso vem no último minuto.

- O tempo é um só para todas as abas do aparelho: usar uma mantém as outras abertas.
- Essa saída vale só para o aparelho parado. O botão "Sair" encerra em todos os aparelhos.
- No celular sem sinal, o tempo também conta.

### Ver o plano e o uso

Abra **Administração > Assinatura & Planos**.

1. Os cartões mostram usuários, animais, fazendas e armazenamento, cada um com o limite do plano.
2. Em "Seu plano", logo abaixo, "Vigência do plano" mostra quantos dias faltam. "Módulos ativos" mostra o que está incluído.
3. Se o plano tiver limite de depósitos, produtos ou máquinas, aparecem também os blocos "Estoque no seu plano" e "Frota no seu plano".
4. Quem tem mais de uma criação no rebanho vê também o bloco "Animais no seu plano", com o uso e o limite de cada uma. O cartão "Animais" mostra a que está mais perto do limite e diz qual é.

| Aviso no cartão                                      | O que quer dizer              |
| ---------------------------------------------------- | ----------------------------- |
| "Sem limite no plano"                                | Aquele item é livre           |
| "92% do limite: perto de acabar"                     | Aviso a partir de 90%         |
| "Limite atingido: suba de plano para cadastrar mais" | Novo cadastro é recusado      |
| "Não foi possível medir agora"                       | A consulta falhou. Não é zero |

Chegar ao limite não apaga nem trava o que já existe. Só o cadastro novo é recusado. **Nascimento é sempre gravado**, mesmo acima do limite de animais.

### Informar os dados de cobrança

1. Abra o bloco "Dados de cobrança".
2. Informe "CPF ou CNPJ". É o único campo obrigatório.
3. Se quiser, informe razão social, e-mail financeiro, celular e endereço. O endereço precisa estar completo ou vazio.
4. Clique em "Salvar dados de cobrança".

Sem documento válido, o pagamento não abre e a tela leva você até este bloco.

### Contratar um plano

1. Na aba "Plano & Upgrade", clique em "MUDAR PARA" no plano escolhido.
2. Leia a confirmação: valor, o que passa do limite e quando começa a valer.
3. Se tiver cupom, digite e clique em "Aplicar". O cupom só vale no começo de um ciclo.
4. Clique em "Continuar para o pagamento" e escolha a forma.

| Forma  | Como funciona                                                       |
| ------ | ------------------------------------------------------------------- |
| Pix    | Escaneie o QR Code ou copie o código. Cai na hora                   |
| Boleto | Copie a linha digitável ou abra o PDF. Compensa em até 2 dias úteis |
| Cartão | Preencha o formulário na própria tela. Cobra todo mês               |

Só aparecem as formas que estão ligadas. Você não sai do sistema para pagar. O número do cartão vai direto ao processador de pagamento e não fica guardado no Tauze.

**O plano só muda quando o pagamento é confirmado.** Pode fechar a janela: a assinatura se atualiza sozinha.

### Trocar de plano

| Troca               | Quando vale                        | Cobrança                                       |
| ------------------- | ---------------------------------- | ---------------------------------------------- |
| Para um plano maior | Assim que o pagamento é confirmado | Só a diferença dos dias que faltam             |
| Para um plano menor | No fim do ciclo já pago            | Nada agora, e sem crédito pelo tempo que sobra |

- Se o uso atual não cabe no plano menor, a tela lista o que reduzir e não deixa confirmar.
- Para desistir da troca agendada, clique em "Manter este plano".
- Com mensalidade vencida, trocar de plano e contratar módulo são recusados. Pague primeiro.

### Contratar ou cancelar um módulo extra

1. Abra a aba "Módulos Extras" e clique em "Adicionar".
2. Confira o valor proporcional e siga para o pagamento. O módulo vale quando o pagamento é confirmado e passa a somar na próxima mensalidade.
3. Para cancelar, clique em "Cancelar". Ele continua até o fim do ciclo pago, sem devolução proporcional.
4. Mudou de ideia antes do fim? "Voltar a contratar" não cobra de novo.

Se a contratação ficou em "Aguardando pagamento", use "Pagar agora" ou "Cancelar".

### Pagar uma fatura e tirar o recibo

1. Abra a aba "Histórico de Faturas".
2. Na fatura em aberto, clique em "Pagar Agora". O sistema reabre a mesma cobrança, sem criar outra.
3. Na fatura paga, clique em "Visualizar Recibo" e em "Imprimir / salvar PDF".

O recibo não substitui a nota fiscal de serviço. Quando a nota existe, o recibo traz o link.

### Quando o teste acaba

O teste dura 14 dias com todos os módulos. Nos últimos 5 dias, uma faixa avisa quanto falta.

Depois do fim aparece a tela "Seu teste grátis terminou", com três caminhos:

- "Ver planos": abre a assinatura;
- "Só consultar meus dados": fecha a tela e deixa ver tudo, sem lançar nada;
- "Baixar todos os meus dados": gera o arquivo completo. Só administrador.

Nada é apagado por causa do fim do teste.

### Quando a mensalidade atrasa

| Tempo de atraso     | O que acontece                            | Aviso na tela        |
| ------------------- | ----------------------------------------- | -------------------- |
| Até 6 dias          | Tudo funciona                             | "Pagamento pendente" |
| A partir de 7 dias  | Consulta tudo, não lança nada             | "Modo consulta"      |
| A partir de 30 dias | Acesso fechado, menos assinatura e perfil | "Acesso suspenso"    |

O bloqueio é feito no servidor. Vale também para o celular e para a chave de integração.

**Para voltar:** pague a fatura em aberto. O acesso normaliza sozinho quando o pagamento é confirmado. Se há duas faturas vencidas, pagar só uma pode não bastar: conta o atraso da que ficou.

Se o aviso diz que o acesso "foi suspenso pela administração da plataforma", pagar não resolve. Use "Falar com o financeiro".

### Cancelar a assinatura

1. Em **Assinatura & Planos**, abra "Cancelar, exportar e encerrar a conta".
2. Clique em "Cancelar assinatura" e leia o resumo.
3. Confirme.

Você usa o sistema normalmente até o fim do período pago. Depois, a conta fica só para consulta e para baixar os dados. Os dados ficam guardados por, no mínimo, 90 dias depois do fim do acesso. Não há devolução proporcional. Cobranças em aberto que ainda não venceram são canceladas; as vencidas continuam devidas.

**Para voltar:** escolha um plano e pague.

### Encerrar a conta e apagar tudo

Só depois de cancelar a assinatura, ou durante o teste.

1. **Baixe seus dados antes**, em "Exportar todos os meus dados".
2. Clique em "Encerrar conta e apagar dados".
3. Digite o nome da empresa e clique em "Agendar exclusão em 30 dias".

Até a data, use "Desistir da exclusão". Depois dela, os dados e os logins são apagados **sem volta**. Durante o teste, agendar a exclusão encerra o teste na hora.

### Painel interno do Tauze (`/saas`)

Área só da equipe dona do sistema. Cliente não entra. Exige verificação em duas etapas sempre.

| Grupo          | Telas                                                                                                            |
| -------------- | ---------------------------------------------------------------------------------------------------------------- |
| Painel         | "Analytics & BI", "Saúde do Sistema"                                                                             |
| CRM & Clientes | "Leads de Vendas" (contatos do site), "Gestão de Tenants" (empresas clientes)                                    |
| Financeiro     | "Monitor de Assinaturas", "Planos & Faturamento", "Catálogo de Add-ons", "Campanhas & Promoções"                 |
| Configurações  | "Identidade Visual", "Tela de Login", "Landing Page", "Gateways de Pagamento", "Comunicados Globais", "Criações" |

**Limite de cada criação.** Em "Planos & Faturamento", ao criar ou editar um plano, "Qtd. de Bovinos" é o limite do gado. Em "Animais das Outras Criações", escolha para cada uma "Não incluída", "Com limite" (e o número) ou "Sem limite". Plano sem limite de bovinos deixa todas sem limite.

**Pacote de animais.** Em "Catálogo de Add-ons", o pacote pergunta a criação e aumenta só o limite dela. "À venda" desligado guarda o pacote sem mostrar aos clientes; quem já contratou continua com ele. Pacote já contratado não troca de criação: crie outro.

**Uso do cliente.** Em "Gestão de Tenants", "Uso de Recursos" mostra os animais. Com mais de uma criação, mostra cada uma.

**Criações.** Em "Configurações > Criações", a situação diz quem pode marcar cada uma em "O que você cria nesta fazenda?": "Guardada" (ninguém), "Em teste" (só as contas de teste da lista) ou "Lançada" (todos). Bovinos está sempre lançada. Antes de lançar, informe o limite dela em cada plano. Tirar uma criação do ar não afeta a fazenda que já a tem.

Para ver os dados de um cliente, a equipe precisa abrir um acesso de suporte com motivo e prazo. O cliente vê esse acesso em **Administração > Logs de Auditoria**, aba "Acessos do suporte".

## Regras de cálculo

### Diferença ao subir de plano

(preço novo - preço atual) x dias que faltam / dias do ciclo. O mínimo cobrado é R$ 5,00. A data da renovação não muda.

Exemplo: de R$ 200 para R$ 320, faltando 15 dias de um ciclo de 30: 120 x 15 / 30 = R$ 60,00 agora. No ciclo seguinte, R$ 320,00.

### Módulo extra

Usa a mesma conta, com o preço do módulo. Exemplo: módulo de R$ 90 por mês, faltando 10 dias de 30 = R$ 30,00 agora.

### Campanha de desconto

O desconto vale sobre o plano, não sobre os módulos extras. Exemplo: 20% em um plano de R$ 400 com módulo de R$ 50: 320 + 50 = R$ 370,00. Quando a campanha acaba, a mensalidade volta a R$ 450,00.

### Percentual do limite

Uso dividido pelo limite, vezes 100. Exemplo: 460 de 500 animais = 92%, e o aviso aparece no sino e no selo ao lado do título "Animais".

No limite de animais contam os que estão no rebanho. Vendidos, abatidos, mortos, descartados e os que ainda vão chegar não contam. Módulo extra de animais soma ao limite do plano.

O limite é contado por criação: bovinos, búfalos, tropa, e ovinos e caprinos juntos. Uma criação cheia não impede o cadastro nas outras. Quando o plano não inclui a criação, o cartão mostra "Fora do seu plano" e o cadastro novo dela é recusado. Hoje as telas cadastram só bovinos.

### Dias de atraso

Conta do vencimento da mensalidade em aberto até hoje. Fatura vencida em 1º de março: no dia 8 completa 7 dias e entra em modo consulta; no dia 31 completa 30 dias e é suspensa. A mudança é feita por uma rotina diária.

## O que este módulo envia e recebe de outros

| Ação                              | Módulo que muda                       | O que muda                                     | Como desfazer                     |
| --------------------------------- | ------------------------------------- | ---------------------------------------------- | --------------------------------- |
| Criar a conta                     | Administração                         | Cria empresa, unidade, fazenda e administrador | Encerrar a conta                  |
| Mudar de plano                    | Todos                                 | Módulos disponíveis e limites                  | Trocar de novo                    |
| Contratar módulo extra            | O módulo contratado, ou o limite dele | Libera a tela ou aumenta o limite              | Cancelar; vale até o fim do ciclo |
| Teste vencido ou 7 dias de atraso | Todos                                 | Consulta sem lançar                            | Contratar ou pagar                |
| 30 dias de atraso                 | Todos, e a chave de integração        | Acesso fechado                                 | Pagar                             |
| Aceitar convite                   | Administração                         | A pessoa entra na lista de usuários            | O administrador remove            |
| Trocar de empresa                 | Todos                                 | Muda os dados na tela                          | Trocar de novo                    |
| Redefinir a verificação de alguém | Acesso da pessoa                      | Ela volta a entrar só com a senha              | Ela ativa de novo                 |
| Enviar o formulário do site       | Painel interno                        | Cria um contato em "Leads de Vendas"           | A equipe exclui                   |

**Recebe:** a contagem de usuários, animais, fazendas, depósitos, produtos, máquinas e arquivos; as regras de senha, sessão e verificação definidas em **Administração > Usuários**.

A mensalidade do Tauze **não** entra sozinha no contas a pagar da fazenda. Lance em **Financeiro**.

## O que foi testado

Os testes automáticos conferem regras isoladas. Os cenários de banco simulam a operação no servidor e desfazem tudo no fim. Este manual leu os arquivos, mas não rodou nenhum.

| Assunto                                                                  | Como foi conferido                                             | Onde está a prova                                                                                                     | Situação                   |
| ------------------------------------------------------------------------ | -------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------- | -------------------------- |
| Cadastro da conta até o painel, senha fraca recusada, primeiros passos   | Uso pelas telas na conta de teste                              | `docs/analise-2026-12-23/levantamento/05-testes-ao-vivo.md`                                                           | Testado                    |
| Mensagens do login, Google que falha, esqueci a senha, aceite dos termos | Teste automático                                               | `src/pages/Auth/telasDeAcesso.test.tsx`                                                                               | Testado                    |
| Cadastro no servidor: documento, WhatsApp, dados de cobrança             | Cenário de banco                                               | `supabase/tests/cenario_pct02_saas14_cadastro.sql`                                                                    | Testado                    |
| Regras dos primeiros passos                                              | Teste automático                                               | `src/components/Onboarding/passosDeImplantacao.test.ts`                                                               | Testado                    |
| Tela de primeiro acesso, inclusive pelo Google                           | Nenhuma prova aberta                                           |                                                                                                                       | Não testado                |
| Voltar à página pedida depois do login                                   | Teste automático                                               | `src/lib/destinoAposLogin.test.ts`                                                                                    | Testado                    |
| Site: links, planos, formulário, falha de rede                           | Teste automático                                               | `src/pages/Inicio/Inicio.test.tsx`                                                                                    | Testado                    |
| Textos do site sem promessa falsa                                        | Teste automático                                               | `src/pages/Inicio/promessas.test.ts`                                                                                  | Testado                    |
| Cookies: "Só essenciais" não liga medição                                | Teste automático e navegador com medição simulada              | `src/pages/Inicio/rastreadores.test.ts`, Lote 5 em `docs/analise-2026-12-23/02-PLANO-IMPLEMENTACAO.md`                | Testado                    |
| Contato gravado e aviso na fila                                          | Cenário de banco                                               | `supabase/tests/cenario_lote5_contato_do_site.sql`                                                                    | Testado                    |
| Chegada do aviso de contato no celular ou no e-mail                      | Registrado no plano como pendente                              |                                                                                                                       | Não testado                |
| Termos e Privacidade: voltar para a página de origem                     | Teste automático                                               | `src/pages/Legal/LegalLayout.test.tsx`                                                                                | Testado                    |
| Aviso de termos atualizados                                              | Teste automático                                               | `src/components/Lgpd/ReaceiteTermos.test.tsx`                                                                         | Testado                    |
| Quando pedir a verificação em duas etapas                                | Teste automático                                               | `src/utils/acessoMfa.test.ts`                                                                                         | Testado                    |
| Verificação opcional e conferida no servidor                             | Cenário de banco                                               | `supabase/tests/cenario_pct07_conta_e_acesso.sql`                                                                     | Testado                    |
| Ler o QR Code e usar código de recuperação pela tela                     | Nenhuma prova aberta                                           |                                                                                                                       | Não testado                |
| Trocar de empresa e recusar empresa alheia                               | Cenário de banco                                               | `supabase/tests/cenario_pct07_conta_e_acesso.sql`                                                                     | Testado                    |
| Convite só vale quando a pessoa aceita                                   | Teste automático                                               | `src/components/Layout/ConvitesPendentes.test.tsx`                                                                    | Testado                    |
| Sessão sem sinal e saída de verdade                                      | Teste automático                                               | `src/contexts/AuthContext.semSinal.test.tsx`                                                                          | Testado                    |
| Aviso "Você ainda está aí?"                                              | Nenhuma prova aberta                                           |                                                                                                                       | Não testado                |
| Tela de teste vencido e "Só consultar meus dados"                        | Teste automático                                               | `src/components/Guards/TrialExpirationGuard.test.tsx`                                                                 | Testado                    |
| Teste de 14 dias; vencido lê e não grava                                 | Cenário de banco                                               | `supabase/tests/cenario_pct02_saas05_trial.sql`                                                                       | Testado                    |
| 7 dias consulta, 30 dias suspenso, volta ao pagar                        | Cenário de banco                                               | `supabase/tests/cenario_pct02_saas06_inadimplencia.sql`, `supabase/tests/cenario_lote4_cobranca_limites_acesso.sql`   | Testado                    |
| Faixas e tela de bloqueio                                                | Teste automático                                               | `src/components/Billing/BillingBanner.test.tsx`                                                                       | Testado                    |
| Troca de plano: diferença, piso, agendamento e excedente                 | Cenário de banco e teste automático                            | `supabase/tests/cenario_pct02_saas09_troca_plano.sql`, `src/utils/trocaDePlano.test.ts`                               | Testado                    |
| Módulos extras                                                           | Cenário de banco e teste automático                            | `supabase/tests/cenario_pct02_saas08_addons.sql`, `src/pages/Admin/components/AcoesDoAddon.test.tsx`                  | Testado                    |
| Campanha de desconto                                                     | Cenário de banco                                               | `supabase/tests/cenario_pct02_saas17_campanha.sql`                                                                    | Testado                    |
| Confirmação de pagamento, repetição e estorno                            | Cenário de banco                                               | `supabase/tests/cenario_cobranca_pct01.sql`                                                                           | Testado                    |
| Pix e cartão pela tela                                                   | Uso na conta de teste, em ambiente de testes dos processadores | Lote 4 em `docs/analise-2026-12-23/02-PLANO-IMPLEMENTACAO.md`                                                         | Testado, sem dinheiro real |
| Boleto pela tela                                                         | Só regras em teste automático                                  | `src/utils/cobrancaGateway.test.ts`                                                                                   | Não testado na tela        |
| Pagamento com dinheiro real                                              | Nenhum registro                                                |                                                                                                                       | Não testado                |
| Dados de cobrança                                                        | Teste automático                                               | `src/pages/Admin/components/DadosDeCobrancaCard.test.tsx`                                                             | Testado                    |
| Limite de animais com nascimento liberado                                | Cenário de banco                                               | `supabase/tests/cenario_pct32_limite_animais.sql`                                                                     | Testado                    |
| Limites de depósitos, produtos e máquinas                                | Cenário de banco                                               | `supabase/tests/cenario_pct02_limites_estoque.sql`, `supabase/tests/cenario_pct36c_limite_e_permissoes.sql`           | Testado                    |
| Cancelar, exportar, agendar e desistir da exclusão                       | Cenário de banco e teste automático                            | `supabase/tests/cenario_pct02_saas10_cancelamento.sql`, `src/pages/Admin/components/EncerramentoDaContaCard.test.tsx` | Testado                    |
| Situação e número da fatura no recibo                                    | Teste automático                                               | `src/pages/Admin/components/reciboFatura.test.ts`                                                                     | Testado                    |
| Acesso do suporte com motivo e registro                                  | Cenário de banco                                               | `supabase/tests/cenario_pct03_painel_suporte.sql`                                                                     | Testado                    |
| Acessibilidade do site, login, cadastro e senha                          | Medição registrada no plano, Lote 12                           | `docs/analise-2026-12-23/02-PLANO-IMPLEMENTACAO.md`                                                                   | Testado                    |
| Telas do painel interno                                                  | Só a configuração do site e do login                           | `src/pages/Admin/SaaSAdminPanel/components/configuracaoDoSite.test.tsx`                                               | O resto não testado        |

## Limites e pendências

- **Publicação:** o plano registra que o site novo está pronto no código e ainda falta publicar. Confira se o endereço público já mostra a versão nova.
- **Termos e Privacidade:** o plano pede revisão por advogado antes de vender (razão social, CNPJ e foro).
- **E-mails de aviso:** o aviso de novo contato por e-mail depende de um serviço ainda não configurado, segundo o plano.
- **Telas fora do plano:** o servidor confere o módulo contratado. A conferência tela por tela no servidor existe, mas está desligada por decisão do dono do sistema.
- **Recibo:** não é nota fiscal.
- **Baixa do atraso:** a mudança para consulta ou suspensão depende da rotina diária e pode aparecer no dia seguinte.
- **Prazos:** os 7 e 30 dias são os valores padrão e podem ser mudados pela equipe do Tauze.
- **"X" dos primeiros passos:** some para a empresa toda e não há botão para trazer de volta na tela.

## Dúvidas comuns

**Preciso de cartão para testar?**
Não. São 14 dias com todos os módulos, sem cartão.

**Paguei e o sistema continua bloqueado. O que faço?**
Pix costuma confirmar na hora; boleto leva até 2 dias úteis. Recarregue a página. Confira também se há outra fatura vencida.

**Meu plano encheu e nasceram bezerros. Vou perder o registro?**
Não. Nascimento é sempre gravado. O que fica recusado é o cadastro manual de animais.

**Escolhi um plano menor e nada mudou.**
É o esperado. Ele vale no fim do ciclo que você já pagou. O botão mostra a data da troca.

**Perdi o celular e não guardei os códigos.**
Peça a outro administrador da empresa para redefinir a sua verificação. Se você é o único, fale com o suporte.

**Recebi um convite, mas já tenho conta. Perco a minha empresa?**
Não. Ao aceitar, você passa a ter as duas e escolhe qual abrir.

**Cancelei. Ainda posso baixar meus dados?**
Sim. Fazem isso administradores, na mesma tela, enquanto os dados estiverem guardados.

**Alguém do Tauze pode ver meus dados?**
Só com um acesso de suporte aberto, com motivo e prazo. Fica tudo registrado na sua auditoria.
