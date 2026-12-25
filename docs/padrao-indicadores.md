# Padrão dos cartões de indicador

Decidido em 24/12/2026. Vale para todos os módulos, inclusive telas novas. Cabeçalho, filtros, cartões de lista e paginação: [padrao-telas.md](padrao-telas.md).

## A regra

1. **Toda tela que mostra indicadores mostra exatamente 4 cartões**, os principais daquela tela. Nem 3, nem 5.
2. **Os 4 têm a mesma largura e a mesma altura**, e são iguais em todas as telas: 200 px de altura (240 px até 25/12/2026), uma linha com 4 colunas iguais.
3. **Nenhuma tela muda esse tamanho.** A medida existe em um lugar só: `src/styles/indicadores.css`.
4. **O que não está entre os 4 não vira cartão.** Se o número ainda é útil, vai para a lista de apoio (`NumerosDeApoio`), logo abaixo.
5. **Um número e, à frente dele, o apoio.** Tudo na mesma linha, à esquerda. O detalhe fica no `subtitle` e aparece ao passar o mouse.
6. **Os 4 cartões ficam sempre no lugar.** Sem dados, o cartão mostra `---` e "Sem dados". Se a consulta falhar, mostra `---` e "Não foi possível carregar". Cartão nunca some e falha nunca vira zero.
7. **Consulta que falhou não é cadastro vazio.** A lista abaixo dos cartões diz que não carregou e oferece "Tentar de novo", em vez de "Nenhum animal cadastrado".

## O desenho

Aprovado em 25/12/2026, depois de comparar com número à direita, ícone à direita e número na linha do nome (recusados).

```
[ícone] Peso Médio
322,6 kg   11,2 @     | 5.669 @
           por cabeça | no total
▁ ▁ ▁ ▅ ▆ █ ▂
jun/26   Mês a mês   dez/26
```

| Parte  | O que tem                                                                                                  |
| ------ | ---------------------------------------------------------------------------------------------------------- |
| Alto   | ícone de 36 px em quadrado colorido, igual em todas as telas (sem anel), e nome do indicador               |
| Meio   | número grande, unidade pequena ao lado e, à frente, o apoio (`change`; sem ele, o `subtitle`)              |
| Rodapé | barras na largura toda e na altura que sobra, sem vão até o número; datas embaixo; sem histórico, apagadas |

### O texto à frente do número

A tela só informa `value`, `change` e `trend`; o cartão monta o resto (`src/components/Cards/partesDoIndicador.ts`):

| A tela informa                                   | O cartão mostra                                    |
| ------------------------------------------------ | -------------------------------------------------- |
| `322,6 kg`                                       | **322,6** e "kg" pequeno                           |
| `507` com `507 ativos`                           | **507** e "ativos" pequeno, sem repetir o número   |
| `11,2 @ por cabeça · 5.669 @ no total`           | duas colunas, valor em cima e descrição embaixo    |
| `Perdendo peso` com `trend` ruim (até 18 letras) | selo vermelho; verde quando o resultado é bom      |
| `3 pastos cadastrados`                           | frase em cinza, em até 3 linhas à frente do número |

- **O texto não desce.** Se faltar largura, o número diminui a letra até o texto caber à frente. Só em cartão muito estreito (menos de uns 260 px) ele vai para a linha de baixo.
- **O texto não repete o nome nem o número.** "Perdendo peso", nunca "Rebanho perdendo peso"; "2.149 títulos" no cartão "Em atraso", nunca "2.149 títulos vencidos".
- **Curto:** até 50 letras, de preferência até 22. Sem seta, etiqueta ou símbolo.
- **Cartão vazio mostra `---` e diz o que falta:** "Sem pesagens", "Cadastrar custo nas dietas". Texto como "Sem custo" nunca vai no lugar do número; o cartão troca sozinho.
- **Barras por mês dizem "Mês a mês"** em qualquer tela; embaixo delas vai só a data, sem o valor.
- **Cor:** verde só para resultado bom, vermelho só para problema; contagem, explicação, variação zero e cartão vazio em cinza.
- **Nada de números acima dos 4 cartões.** Outros números e avisos da tela ficam abaixo (`NumerosDeApoio`), com 24 px de distância.
- **Título do painel diz o módulo:** "Painel do estoque", "Painel de compras", nunca só "Painel". O caminho usa o nome do menu: "Estoque", "Financeiro", "Vendas", "Máquinas".

As travas ficam em `src/__tests__/unit/padraoIndicadores.test.ts` e `src/components/Cards/partesDoIndicador.test.ts`.

Em tela estreita os 4 continuam iguais entre si: 2 + 2 até 1024 px e um embaixo do outro até 640 px. No Modo TV todos crescem juntos.

A regra não obriga a criar indicador onde não há: cadastro, configuração, relatório e lançamento de campo seguem sem cartões.

## Como escolher os 4

- Responde à pergunta que traz a pessoa à tela? Fica.
- É parte de outro cartão (entradas dentro do resultado)? Entra no texto do outro.
- Já aparece em outro quadro da mesma tela (total de uma lista, por exemplo)? Sai.
- Só conta cadastros? Sai antes dos que mostram dinheiro, desempenho ou risco.

## Como fazer

```tsx
<div className="next-gen-kpi-grid">
  {loading
    ? [0, 1, 2, 3].map((i) => <KPISkeleton key={i} />)
    : stats.map((s) => <TauzeStatCard key={s.label} {...s} />)}
</div>

<NumerosDeApoio titulo="Outros números" itens={[{ rotulo, valor, detalhe }]} />
```

Para os cartões ficarem fixos sem dados:

- **Tela que usa `useReportData`:** cadastre os 4 rótulos em `src/constants/cartoesDaTela.ts`, iguais aos do relatório. O resto é automático.
- **Tela com consulta própria:** comece a lista com `cartaoSemDados({ label })`, nunca com `[]`; se a consulta falhar, use `cartaoSemDados({ label }, true)`.
- **Grade que só existe quando há dados:** coloque `<CartoesSemDados rotulos={[...]} carregando={...} falhou={...} />` no lugar dela.
- **Lista vazia por falha:** `<FalhaAoCarregar oQue="os animais" aoTentar={refresh} />` no `emptyState`.

### As barras

**As barras são o histórico do próprio número, mês a mês, nos últimos 7 meses.** A última barra é o mês atual e bate com o número do cartão quando ele é do mês ou da posição de hoje. Dois cartões nunca mostram a mesma série.

| Situação                                           | O que aparece                                    |
| -------------------------------------------------- | ------------------------------------------------ |
| Nada aconteceu no mês (vendas, saídas)             | zero                                             |
| Não havia base para a conta (média, %)             | barra apagada, "Sem base"                        |
| O passado não foi guardado                         | "Sem histórico"                                  |
| O número está filtrado e o histórico não acompanha | "Sem histórico" (`semHistorico: true` no cartão) |

- **Tela que usa `useReportData`:** diga o histórico no próprio cadastro do cartão, em `cartoesDaTela.ts` (`c('GMD Médio', 'rebanho.gmd')`). A conta fica na função `indicadores_historico` do banco. A consulta é separada: os números aparecem primeiro e as barras chegam depois.
- **Tela com consulta própria:** use `src/utils/historicoMensal.ts`. `historicoPorMes` para o que aconteceu no mês (soma, contagem, média); `historicoNoFimDoMes` para como estava no fim do mês (abertos, saldo, cadastrados); `historicoPorFaixa` para cotações. Passe a lista completa, nunca só a página aberta.
- **Número novo sem passado:** deixe `sparkline: []`. Não use a série de outro cartão para preencher.

Sem histórico hoje, porque o sistema não guarda o passado: Pastos em Descanso, Sem acesso há 60 dias e Usuários com 2FA. Ainda sem barras: Empresas, Usuários, uso do plano e parte dos cartões dos painéis de Frota, Estoque e Compras.

Não use `style` na grade, não escreva `.next-gen-kpi-grid` nem `.tauze-kpi-card` no CSS da página e não monte cartão próprio com `div`.

## O que mudou em cada tela

| Tela                       | Antes              | Os 4 de agora                                                                             | Para onde foi o resto                                         |
| -------------------------- | ------------------ | ----------------------------------------------------------------------------------------- | ------------------------------------------------------------- |
| Início (Painel)            | 8                  | os 4 escolhidos em "Personalizar"; padrão: Saldo em Caixa, Resultado do Mês, Rebanho, GMD | os demais seguem disponíveis em "Personalizar"                |
| Painel do rebanho          | até 8              | Rebanho, GMD, Taxa de Lotação, Animais em Carência                                        | lista "Custo e margem"                                        |
| Indicadores do rebanho     | 7                  | Mortalidade, Desfrute, Lotação média, Arrobas produzidas                                  | lista "Outros números do período"                             |
| Nutrição                   | 5                  | Diária média (ou Custo/kg MS), Conversão Alimentar, Consumo de MS, Suplemento a Pasto     | "Dietas Formuladas" saiu: a lista da tela já mostra as dietas |
| Nutrição, leitura de cocho | +3                 | os 4 da Nutrição                                                                          | lista "Cocho"                                                 |
| Reprodução, protocolos     | +1                 | os 4 da Reprodução                                                                        | lista "Protocolos"                                            |
| Protocolo (detalhe)        | 4 de outro tamanho | os mesmos 4, no cartão padrão                                                             |                                                               |
| Vendas (Painel)            | 5                  | Faturado no ano, Pipeline Ativo, Pedidos Entregues, Caixa de ajuste da B3                 | a carteira já tem quadro próprio na tela                      |
| Compras (Painel)           | 5                  | Saving Contratado, Exposição de Caixa, Acuracidade NF x Pedido, Notas sem Título a Pagar  | "Agilidade de Fluxo" na lista de apoio                        |
| Fluxo de caixa             | 5                  | Saldo em contas, Resultado, Fôlego de caixa, CPV dos vendidos                             | entradas e saídas dentro do cartão do resultado               |
| Resultado (DRE)            | 3                  | Receita, Custos e despesas, Resultado, Margem                                             |                                                               |
| Calculadora de Base        | 4 + 2              | Preço da praça, Futuro, Base, Contratos                                                   | lista "Resultado da proteção"                                 |
| Ofertas                    | 3                  | Melhor oferta, Preço da praça, Oferta contra o indicador, Ofertas vigentes                |                                                               |
| Assinatura                 | 6                  | Usuários, Animais, Fazendas, Armazenamento                                                | lista "Seu plano"                                             |
| Empresas                   | 3                  | Unidades, Fazendas, Área, Governança Fiscal                                               |                                                               |
| Logs de Auditoria          | 1                  | Registros, Inclusões, Alterações, Exclusões, sempre nos filtros escolhidos                |                                                               |
| Painel SaaS, visão geral   | 3                  | MRR, Inadimplência, Novos clientes, Clientes na base                                      |                                                               |

As outras telas já tinham 4 e passaram a usar a mesma medida.

## O que impede de voltar

`src/__tests__/unit/padraoIndicadores.test.ts` roda a cada envio e falha se uma tela tiver mais ou menos de 4, se um cartão ficar fora da grade, se uma página mudar o tamanho ou se os cartões puderem sumir (rótulos fixos faltando, lista que começa vazia, grade que depende dos dados). O limite do Início é testado em `src/pages/Dashboard/kpiCatalog.test.ts`.

`src/__tests__/unit/barrasDosIndicadores.test.tsx` falha se dois cartões da mesma tela usarem a mesma série, se um histórico cadastrado não existir no banco ou se a função antiga (`buildSparkline`, que dividia só a página aberta) voltar.

A trava lê o código. Listas montadas em tempo de execução por caminho novo precisam ser conferidas na tela.
