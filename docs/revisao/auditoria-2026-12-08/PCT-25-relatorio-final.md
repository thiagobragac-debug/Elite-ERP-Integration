# PCT-25 — Compras: relatório final (16/12/2026)

Pacote: COM-03, COM-05, COM-06, COM-16, COM-17, COM-18 (e COM-07 item 5, com o PCT-16).
Legenda: **Tela** = visto na 5180 com dados ZZ25 e apagado depois (contagens 0). **SQL** = só cenário em rollback.

## 1. Entregue

| Item                     | Regra de negócio                                                                                                                                                                                                                                                                                                                               | Migration                 | Tela / SQL                                                                                 |
| ------------------------ | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------- | ------------------------------------------------------------------------------------------ |
| COM-03 cotação por grupo | Uma solicitação com vários itens gera um mapa por item no mesmo `grupo_id`. A lista mostra uma linha por grupo; a matriz compara itens x fornecedores e permite "grupo inteiro" por fornecedor ou escolha item a item. Contratar encerra todos os mapas do grupo e o pedido traz os itens do fornecedor vencedor; a solicitação vira Atendida. | 20270304100000            | Tela (matriz, contratar escolhas); SQL (pedido do grupo)                                   |
| COM-05 nota x pedido     | A nota é conferida contra o pedido: preço, quantidade (com tolerância), item fora do pedido e frete. Divergência só entra com aprovador, que a registra.                                                                                                                                                                                       | 20270304100000            | SQL (35/0)                                                                                 |
| COM-06 custo             | IPI, ICMS-ST e seguro entram no custo do item; opção de creditar; confirmação se o total não fecha.                                                                                                                                                                                                                                            | 20270304100000            | SQL                                                                                        |
| COM-16 XML               | Unidade do XML (saco) converte pela embalagem ou fator do cadastro; sem conversão o item fica pendente. Lê lote/validade; destinatário de outro CNPJ pede confirmação; devolução/complementar recusadas; chave com dígito e única.                                                                                                             | 20270304100000            | Tela (SC x60 = 2400 kg); fixtures de XML testadas                                          |
| COM-17 retenções         | ISS, IRRF, CSRF e INSS viram títulos a recolher; PF não retém federal.                                                                                                                                                                                                                                                                         | 20270304100000            | SQL                                                                                        |
| COM-18 Funrural          | Compra de gado de produtor rural PF: a empresa retém INSS/RAT (1,3%) e SENAR (0,2%) sobre o valor, se ligado em Configuração fiscal; o fornecedor pode "não reter"; na compra o usuário pode zerar com motivo (mín. 5 letras). A retenção sai das parcelas do vendedor e vira 2 títulos a recolher no dia configurado.                         | 20270309100000 (aplicada) | Tela (config, fornecedor, prévia R$ 150 sobre R$ 10.000, "não reter" com motivo); SQL 15/0 |
| PCT-25d nota x acerto    | Quando a chegada muda o valor da compra (peso, quebra, morte do vendedor ou valor final manual), a nota de entrada recebe a mesma diferença em valor_total e valor_liquido e uma observação de/para. Sem acerto de valor a nota não muda; compra sem nota segue normal.                                                                        | 20270325100000 (aplicada) | Tela (36.000 -> 32.400; sem acerto 36.000); SQL 8/0                                        |

## 2. Validação de tela do fechamento (17/12/2026, 5180, Elite Agro, dados ZZ25E/ZZA8 apagados)

- **Compra de gado com Funrural PF (visto na tela e no banco):** fornecedor PF produtor rural, valor fechado R$ 10.000, 4 cabeças. A prévia mostrou "Retenção de R$ 150,00 (INSS/RAT R$ 130,00 + SENAR R$ 20,00)". Registrada: parcela do vendedor R$ 9.850 (venc. 16/01/2027), 2 títulos a recolher (R$ 130 e R$ 20, venc. dia 20), lote com funrural_retido 150 e nota de entrada de R$ 10.000.
- **Gerar pedidos do grupo (visto na tela):** grupo de 2 itens, contratado pelo fornecedor mais barato; "Gerar pedido" abre o pedido já com os 2 itens (100 kg e 50 doses a R$ 60, total R$ 9.000); salvo como OC "Homologado" (R$ 9.000, 2 itens). O botão só aparece com o grupo contratado.
- **KPI "Mapas em análise" (achado, corrigido no código):** contava mapas (3) enquanto a lista mostra processos (1 grupo + 1 solto = 2). Agora conta linhas da lista (`contarProcessosEmAnalise`, com teste). A 5180 serve a main, então a correção só aparece depois do merge; o número 3 vs 2 foi visto na tela antes da correção.
- **Período fechado (só SQL):** a chegada com acerto num mês fechado é recusada com `PERIOD_CLOSED` e a compra segue Pendente (`cenario_pct25d_gatilhos_periodo.sql`, 2/0). Pela tela não fechei o período do Elite Agro: o auto mode bloqueou a ação por alterar um dado real do cliente; não foi reexecutada de outro jeito.
- **Alçada (só leitura do gatilho):** o dono é Super Admin e passa na regra, então só um perfil operador testaria; pendência de teste.
- **Categoria padrão na nota e na retenção (COM-07 item 5):** validado na tela pelo PCT-16 (migration 20270403100000 aplicada); eu não repeti.

## 3. Gatilhos sobre a nota ajustada (período e alçada)

- **Período fechado:** a chegada com acerto é recusada inteira com `PERIOD_CLOSED`; reabrir o período em Administração libera.
- **Alçada:** nota avulsa acima de `compras_nota_sem_pedido_ate` exige quem aprova em compras ou em compras de animais; um acerto que leve a nota acima do limite é recusado para perfil sem essa ação (`NOTA_SEM_PEDIDO`).

## 4. Pendências

- Do dono: XML real de fornecedor (COM-16); definição fiscal do Funrural com o contador (D-04); códigos de recuperação do painel.
- Teste da alçada com um perfil operador e o fechamento de período pela tela (decisão do dono, dado real).
- Merge da branch para a correção do KPI aparecer na 5180.
- A linha de configuração fiscal do Elite Agro ficou com a retenção de Funrural desligada (padrão); não a apaguei por não saber se era só minha.
