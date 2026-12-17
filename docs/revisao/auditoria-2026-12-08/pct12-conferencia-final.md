# PCT-12 — conferência final item a item (17/12/2026)

Refeita no código e no banco de 17/12, não copiada do que foi visto antes. Tela: servidor 5180 (main), login de administrador; "simulado" = perfil trocado só na aba.

**A** visto na tela · **B** só SQL ou teste automático · **C** não feito · **D** depende do dono

## Achados do pacote

| ID            | Critério de aceite                              | Situação                        | Prova                                                                                                                                                                                                    |
| ------------- | ----------------------------------------------- | ------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| INT-06        | Rebanho do painel = animais vivos               | **A**                           | Painel, hub e Assinatura mostraram 4; banco na rodada anterior: painel, `get_animal_stats` e SELECT = 7. O animal em embarque, que antes divergia, foi unificado pelo PCT-38                             |
| INT-06        | Recebido e resultado certos                     | **A**                           | Resultado do Mês −R$ 36.369 = coluna dez/26 da DRE (−36.369,05); Saldo R$ 15.835 = soma das contas (15.834,56)                                                                                           |
| INT-06        | Nenhuma consulta a tabela inexistente           | **A**                           | Painel sem erro                                                                                                                                                                                          |
| REL-03.1      | Só rebanho ativo                                | **A**                           | Idem INT-06                                                                                                                                                                                              |
| REL-03.2      | ECC da fonte real                               | **A** vazio · **B** regra       | Não há escore lançado; o cartão diz isso. Filtro "só quem está no rebanho" no código                                                                                                                     |
| REL-03.3 e .4 | "EBITDA" e "Fluxo de Caixa" trocados            | **A**                           | Resultado do Mês e Saldo em Caixa                                                                                                                                                                        |
| REL-03.5      | Diesel pelos abastecimentos                     | **A**                           | 550 L em 15/12; hoje sem abastecimento                                                                                                                                                                   |
| REL-03.6      | Meta de GMD do lote, ou "defina a meta"         | **B**                           | **Estava errado até hoje** (0,80 fixo). Corrigido em 2f5de7fb, com teste; consulta conferida no banco. Falta ver na tela depois do merge                                                                 |
| REL-03.6      | Peso-alvo do cadastro; sem texto "IA"           | **B** peso · **A** texto        | O código lê o parâmetro da fazenda (500 kg no banco); sem lote com duas pesagens, o peso não aparece na tela hoje                                                                                        |
| REL-03.7      | Mortalidade e custo por @                       | **A**                           | Mortalidade 25,0%; custo da @ produzida R$ 15 em 15/12, hoje sem base                                                                                                                                    |
| REL-03.8      | Lotação em UA/ha                                | **A**                           | 0,07 UA/ha                                                                                                                                                                                               |
| REL-03.9      | Permissão                                       | **A** simulado · **B** servidor |                                                                                                                                                                                                          |
| VIVO-01       | 1 dia de trato = "Sem base"                     | **A**                           | Nutrição mostra "Sem base" e o que falta                                                                                                                                                                 |
| VIVO-01       | 30 dias, 9 kg MS, ganho 1,2 = 7,5               | **B**                           | Cenário SQL: 7,50. Nunca houve trato e pesagem suficientes para ver um valor na tela                                                                                                                     |
| NUT-03        | Sal fora da conversão e do consumo              | **A** vazio · **B** valor       | Cenário: 7,5 não muda com sal; suplemento 100 g/cab/dia                                                                                                                                                  |
| REL-01        | Cada cartão abre o que promete                  | **A**                           | 28 relatórios abertos (19 do PCT-12, 9 novos do PCT-35), título e colunas conferidos. Vazios hoje por falta de dado: Confinamento, Financiamentos, os 5 da Frota, Pedidos de Compra e Contratos de Venda |
| REL-01        | Contagem por categoria; sem selo de integridade | **A**                           | 5 + 11 + 5 + 2 + 4 + 1 = 28                                                                                                                                                                              |

## Demais pedidos do pacote

| Item                                                 | Situação                        | Prova                                                                                                             |
| ---------------------------------------------------- | ------------------------------- | ----------------------------------------------------------------------------------------------------------------- |
| RPCs quebradas removidas (2) e sem uso removidas (7) | **B**                           | As 9 não existem mais no banco; nenhuma tela reclama                                                              |
| Leitura por módulo nas RPCs de indicador             | **B** servidor · **A** simulado | Cenário 63/0 no banco de hoje                                                                                     |
| Fazenda em GMD por lote e linha do tempo             | **B**                           | Mesmo cenário                                                                                                     |
| Plano com "Pecuária" vê relatórios e cartões         | **B**                           | Teste automático. O cliente de teste não tem esse plano                                                           |
| 12b: armazenamento                                   | **A**                           | 0 → 293 KB → 0 com anexo de teste, em 16/12                                                                       |
| 12b: cartão Animais da Assinatura                    | **A**                           | 4 na Assinatura, no painel e no hub                                                                               |
| 12c: REB-32 etapa 1                                  | **A** simulado · **B** servidor | Cenário 42/0 no banco de hoje                                                                                     |
| 12d: REB-32 etapa 2                                  | **A** simulado · **B** servidor | Cenário 44/0 no banco de hoje                                                                                     |
| 12d: busca de animal e lote na saída de insumo       | **A**                           | Acha lote e animal vivo, não lista abatido                                                                        |
| Aviso de Termos legível no tema escuro               | **B**                           | Contraste 1,0 → 17,1:1 medido com as cores do tema; falta ver o aviso após o merge                                |
| 12e: REB-32 etapa 3 (40 tabelas)                     | **D**                           | Pronta. Ensaio 72/0 no banco de hoje; matriz reconferida contra os relatórios novos                               |
| 12e: auditoria por módulo                            | **D**                           | Pronta, mesmo ensaio. **Até aplicar, qualquer login da empresa lê contas bancárias e contratos por `audit_logs`** |

## Não feito (C), e para onde vai

- Auditoria não separa por fazenda: usuário restrito a uma fazenda, com Pecuária, vê registros das outras. Já era assim. Precisa de pacote próprio.
- Tabelas fora do rebanho ainda abertas a qualquer login da empresa (Frota, notas fiscais, períodos contábeis, configuração fiscal): pacote próprio.
- Conferência com um usuário limitado de verdade: depende de um login desses. Até aqui, só simulado na tela e provado por SQL.
