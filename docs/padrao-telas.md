# Padrão das telas

Decidido em 24/12/2026. Vale para todos os módulos, inclusive telas novas. Os 4 cartões de indicador têm regra própria: [padrao-indicadores.md](padrao-indicadores.md).

## A regra

1. **Toda tela de gestão tem a mesma ordem, de cima para baixo:**
   1. caminho ("Rebanho > Evolução do rebanho"), título, uma frase de explicação e, à direita, os botões de ação;
   2. seletor de criação (`SeletorDeCriacao`), só nas telas do Rebanho e só com duas criações ou mais;
   3. os 4 indicadores;
   4. barra com as abas da tela, quando a tela tem partes (Máquinas, Fretes, Pneus...);
   5. barra de filtros, com o botão de exportar no fim;
   6. conteúdo: lista, cartões ou quadro;
   7. paginação.
2. **Todo cartão de lista tem a mesma medida em todas as telas:** 226 px de altura e um terço da largura da tela, com 24 px entre um e outro. O conteúdo é que se ajusta: nome em uma linha com a situação ao lado, um aviso (o mais grave, com "+1" para os outros) e o resto na ficha. Em 25/12/2026 o cartão de Lotes tinha 310 px e o de Animais 226 px, porque cada tela crescia até caber. No código a medida é altura mínima, e não fixa: em 24/12/2026 a altura fixa cortou situação, avisos e rodapé. Cartão que passa de 226 px na largura de 1410 px está com conteúdo demais e deve ser enxugado.
3. **O conteúdo não muda o cartão.** Nome grande é cortado com "..." e aparece inteiro ao passar o mouse; detalhe em excesso é cortado e fica na ficha.
4. **Enquanto carrega, o lugar do cartão tem o desenho e a medida do cartão.** A tela não muda de formato quando os dados chegam.
5. **Nenhum filtro fica fora da barra de filtros.** Período, depósito, ano, "mostrar só...", busca e abas ficam dentro dela, em todas as telas. No cabeçalho só ficam ações: novo, importar e documentos com nome próprio (declaração de rebanho, arquivo do contador). Exportar o que está na tela fica na barra.
6. **Aviso não vira faixa na tela.** O limite de animais do plano aparece no sino e em um selo pequeno ("507/500") ao lado do título "Animais".
7. **Cartão sem símbolo decorativo:** nada de emoji, "#" antes do brinco ou rótulo sem valor. Linha sem dado não aparece.
8. **Toda tabela tem o mesmo desenho:** cabeçalho verde em fundo claro, números à direita, total na última linha em negrito. Coluna sem nenhum movimento não aparece na tela, só na exportação.
9. **Exportar é um botão só**, o último da barra, com Excel (.CSV), Excel (.xlsx) e PDF no menu.
10. **O endereço acompanha o nome do módulo.** Rebanho fica em `/rebanho/...`; os endereços antigos (`/bovinocultura/...`) levam para o novo.
11. **A medida existe em um lugar só:** `src/styles/telas.css`. Nenhuma página redefine essas classes, nem em `.css` próprio nem em `<style>`.

## Que peça usar

| Preciso de                               | Uso                                                                                                 |
| ---------------------------------------- | --------------------------------------------------------------------------------------------------- |
| Cabeçalho                                | `<header className="page-header">` com `Breadcrumb`, `page-title`, `page-subtitle` e `page-actions` |
| 4 indicadores                            | `next-gen-kpi-grid` com `TauzeStatCard`; sem dados, `CartoesSemDados`                               |
| Mais números que os 4                    | `NumerosDeApoio`, abaixo da barra                                                                   |
| Filtros e abas                           | `tauze-controls-row`                                                                                |
| Exportar                                 | `BotaoExportar`                                                                                     |
| Lista com páginas                        | `ModernTable`                                                                                       |
| Quadro curto com total                   | `TabelaResumo`                                                                                      |
| Tabela escrita à mão em janela ou painel | `<table className="tabela-quadro">`                                                                 |
| Dois quadros lado a lado                 | `quadros-lado-a-lado`                                                                               |
| Cartões                                  | `cartoes-lista` com `cartao-lista`                                                                  |
| Aviso curto acima do conteúdo            | `<p className="aviso-da-tela">` (`erro` em vermelho)                                                |
| Consulta que falhou                      | `FalhaAoCarregar`                                                                                   |

## Medidas

| Parte                     | Medida                                                                          |
| ------------------------- | ------------------------------------------------------------------------------- |
| Título                    | 2,5 rem; ações à direita, na mesma linha                                        |
| Distância entre as partes | 24 px                                                                           |
| Barra de filtros          | uma linha: abas, busca, lista ou cartões, filtros e exportar                    |
| Busca e grupos de botões  | 48 px de altura                                                                 |
| Cartões por linha         | 3; 2 até 1400 px de tela; 1 até 1100 px                                         |
| Cartão de lista           | no mínimo 226 px de altura; ícone e ações com 130 px                            |
| Cartão "Novo ..."         | a mesma medida, sempre o último da grade                                        |
| Aviso "Nenhum ..."        | a mesma medida, com o texto no centro (`cartao-lista vazio`)                    |
| Campo dentro da barra     | 44 px de altura, nome à esquerda (`barra-campo`, `barra-marcar`)                |
| Paginação                 | a mesma embaixo da tabela e dos cartões; "por página" fica nela, nunca na barra |

Quando a barra tem menos de 1000 px, as abas passam para a linha de cima. Se as abas não cabem, elas rolam de lado; a barra não quebra.

## Ordem dos módulos

Início, Campo, Administração, Mercado, Rebanho, Máquinas, Estoque, Compras, Vendas, Financeiro e Relatórios. Definida pelo usuário em 25/12/2026.

- Vale para o menu, a busca (Ctrl + K), a escolha de módulos no cadastro de planos e módulos extras, as permissões do perfil e as categorias da Central de Relatórios.
- Haras, que só aparece para quem contratou, fica logo depois de Rebanho. A linha Aprovações, de quem aprova sem ver a Administração, fica no lugar dela.
- Módulo novo entra ao lado do assunto mais próximo; mudar a ordem só a pedido. O teste `src/__tests__/unit/ordemDosModulos.test.ts` reprova qualquer lista fora dela.

## Lista (ModernTable)

- Nada corta: a coluna Ações fica presa à direita e não pode cobrir a coluna do lado. Os botões têm 30 px, com 2 px entre eles; até seis cabem em uma linha.
- Lista com menos de 1.100 px de largura: os botões passam para linhas de três.
- Celular (até 640 px): cada linha vira um cartão, com o nome da coluna à esquerda e o valor à direita. É o normal de toda lista; `mobileCards={false}` só com motivo.
- Título de coluna curto: "Status", não "Status Operacional".
- Número com unidade ("0,9 kg/d", "146 dias") não quebra. Frase longa em etiqueta quebra dentro dela, sem vazar.

- **Clicar na linha abre o registro**, em toda tabela. A linha aciona um botão que ela já mostra, nesta ordem: Dossiê ou Detalhes; se não houver, Editar; por último, Histórico. Quem não pode editar não passa a editar pelo clique. Linha só com ações que gravam algo (aprovar, dar baixa, excluir) não responde. Botões, caixa de seleção e links da linha continuam fazendo só o que dizem, e arrastar para copiar um texto não abre nada.
- A regra fica em `src/lib/cliqueNaLinha.ts` e já vem no `ModernTable`. Tabela escrita à mão com registros: `<table className="tabela-quadro" {...cliqueNaLinha}>`. O botão precisa ter nome (`title` ou `aria-label`), porque é por ele que a linha sabe o que abrir. `onRowClick` só para abrir algo que não está nos botões.
- **Marcar linhas abre a barra de seleção**, a mesma em toda lista: flutua no pé da página, e o cabeçalho não muda. O modelo é o de Contas a Pagar, escolhido pelo usuário em 25/12/2026: círculo verde com o total, nome do que foi marcado, "Cancelar" e a ação principal em verde, à direita. Quando a tela tem outras ações, elas ficam no menu "Mais ações"; nunca uma fileira de botões. "Selecionar todos do filtro" é um link ao lado do nome. No código: `BarraDeSelecao` (`src/components/DataTable/BarraDeSelecao.tsx`), depois da lista.
- A coluna Ações tem a mesma cor do resto da linha, no título e no corpo. Em 25/12/2026 ela tinha fundo branco fixo e parecia destacada de propósito.

## Dicas

Decidido pelo usuário em 25/12/2026. Vale para todos os módulos, inclusive telas novas.

- Nenhuma tela tem faixa de dica entre o título e os indicadores. Foram recusadas a faixa, a linha no cabeçalho e o balão.
- A dica é uma frase dentro do formulário, na hora de usar: classe `dica-do-formulario`, logo abaixo do campo a que se refere. Sem caixa, sem fundo e sem ícone.
- Atalho para outra ação, como "É um lote inteiro? Abrir pesagem em massa", fica no canto direito da linha do título da seção, para não empurrar os campos. Some quando a pessoa começa a preencher.
- Explicação mais longa vai para a ajuda da tela (`public/ajuda`), que abre no "?" do topo.
- Aviso não é dica: erro, dado que não carregou, cotação atrasada e bloqueio continuam visíveis na tela.

## Como fazer

```tsx
<div className="tauze-controls-row">
  <div className="tauze-tab-group">...</div>
  <div className="tauze-search-wrapper">...</div>
  <div className="view-mode-toggle">...</div>
  <div className="tauze-filter-group">...</div>
</div>

<div className="cartoes-lista">
  {loading ? <CartoesCarregando /> : itens.map((i) => (
    <div key={i.id} className="cartao-lista active">
      <div className="card-left-section">...</div>
      <div className="card-main-content">...</div>
    </div>
  ))}
  <button className="cartao-novo">...</button>
</div>

<Paginacao solta pagina={pagina} total={total} porPagina={12} aoMudar={setPagina} />
```

Campo de filtro dentro da barra:

```tsx
<label className="barra-campo">Depósito <select className="tauze-input">...</select></label>
<label className="barra-marcar"><input type="checkbox" /> Só ofertas vigentes</label>
<button className="icon-btn-secondary com-numero" title="Ocultar animais em carência (139)">...</button>
<span className="barra-texto">explicação curta</span>
<strong className="barra-total">Total: R$ 0,00</strong>
```

## Modelo para tela nova

```tsx
<div className="animate-slide-up">
  <header className="page-header">
    <Breadcrumb paths={[{ label: 'Rebanho', href: '/rebanho/dashboard' }, { label: 'Nome da tela' }]} />
    <h1 className="page-title">Nome da tela</h1>
    <p className="page-subtitle">Uma frase.</p>
    <div className="page-actions">...</div>
  </header>

  {dados ? <div className="next-gen-kpi-grid">4 TauzeStatCard</div> : <CartoesSemDados rotulos={[...]} />}

  <div className="tauze-controls-row">
    ...
    <div className="barra-folga" />
    <BotaoExportar aoExportar={exportar} />
  </div>

  <ModernTable ... />
</div>
```

A tela pronta para copiar é `src/pages/Bovinocultura/LotManagement.tsx`. Tela com abas que mudam os indicadores: `PainelRebanho.tsx`, na mesma pasta.

## Fora da regra

- Telas só de lançamento ou de configuração (Requisições, Recebimento, Saldo inicial, Integrações, Contabilidade, Configurações): têm o cabeçalho padrão e não têm indicadores nem barra.

- Quadros de etapas (funil de vendas, manutenção, pedidos): a coluna define a largura.
- Relatórios: o menu ao lado ocupa parte da tela, então a largura é menor; altura mínima e distância são as mesmas.
- Modo campo: feito para o celular, com botões grandes.

## Por que a tela mudava sozinha

A barra de filtros tinha 5 definições e cada página trazia a sua. O estilo de uma página continua valendo depois que se sai dela, então o formato dependia da ordem em que as telas eram abertas. Foram retiradas 663 regras repetidas de 30 arquivos. O teste `src/__tests__/unit/padraoTelas.test.ts` reprova quem voltar a criar uma, tela do menu sem o cabeçalho padrão, barra acima dos indicadores, filtro fora da barra, botão de exportar solto, tabela sem o desenho do sistema e link para o endereço antigo.

## Enquanto a tela carrega

- **Entrando no sistema (acesso ainda não conferido):** `TelaDeEspera`, sem desenho de tela.
- **Módulo abrindo:** `EsperaDaTela` (`src/components/Feedback/EsperaDaTela.tsx`), pela função `S` de `src/routes/carregando.tsx`. Mostra a moldura padrão: cabeçalho, 4 cartões, barra e linhas. Só formulário usa outro desenho.
- **Tabela esperando os dados:** `ModernTable` com `loading`. Mostra uma faixa por linha, sem nomes nem divisão de colunas.
- **Regra:** nunca desenhar colunas antes dos dados. Em 24/12/2026 a tela mostrava 4 colunas genéricas, depois as da tabela vazia e por fim as definitivas; parecia defeito.

## Telas do Campo

O Campo (`/rebanho/campo` e `/frota/campo`) é usado em pé, com uma mão e às vezes sem sinal. Não usa a moldura das telas de gestão, e sim `src/components/Campo`:

- uma decisão por tela: a tarefa, os animais e depois o que fazer com eles;
- `CabecalhoDaTarefa`: seta de voltar, nome da tarefa e aviso de sinal;
- `PeDoCampo`: o botão principal, sempre no pé, acima do teclado; com o Campo em tela cheia ele ocupa o lugar da barra de baixo;
- cada tarefa tem a sua tela: nenhuma abre o painel lateral (`SidePanel`) das telas de gestão, mas a gravação é a mesma função e a mesma fila;
- celular, tablet e o computador marcado como "só o Campo" mostram o Campo em tela cheia (`useCampoNoAparelho`), sem menu e sem barra de cima;
- em tela larga (900 px ou mais) a tarefa usa o painel de balança, escolhido em 25/12/2026 (`campo-painel`, até 1.280 px): `campo-ficha` à esquerda diz quem está sendo lançado, `campo-acao` à direita tem o que se preenche, com o botão embaixo; na escolha, a busca fica à esquerda e a lista (`campo-lado`) à direita; no celular, uma coluna e o botão fixo no pé;
- a tela só pede o que muda de um lançamento para o outro; o que o sistema já sabe ou quase nunca muda fica em `MaisDados`, uma linha com o resumo e "Mudar", que abre sozinha quando falta algo; o que o aparelho lembra passa por `src/lib/campoMemoria.ts`;
- campos com 50 px de altura ou mais e letra de 17 px;
- nome, endereço e permissão de cada tarefa saem só de `src/constants/tarefasDoCampo.ts`.
