export interface Pergunta {
  q: string;
  a: string;
}

/** Perguntas da página pública. O admin pode trocar a lista inteira em landing_faq_items. */
export const PERGUNTAS: Pergunta[] = [
  {
    q: 'O sistema funciona sem internet no campo?',
    a: 'Nas tarefas de campo, sim: pesagem em lote, manejo sanitário, trato, abastecimento, eventos reprodutivos, remanejamento e o checklist diário da frota. Com sinal, toque em "Preparar para o campo" no menu: o sistema guarda no aparelho os animais, lotes, produtos, máquinas e saldos da fazenda. Sem sinal, você abre a tela, lança, e os registros ficam guardados e são enviados sozinhos quando a conexão volta, sem duplicar. As demais telas (financeiro, relatórios, cadastros) precisam de internet.',
  },
  {
    q: 'Quais balanças e bastões funcionam?',
    a: 'Balanças Tru-Test, Gallagher, Coimma e Digistar com Bluetooth BLE conectam direto em celular ou tablet Android e em computador, sempre pelo Chrome ou Edge. Por cabo USB, só no computador. No iPhone e no iPad o navegador não permite a conexão: a pesagem é digitada na mesma tela. Bastões que funcionam como teclado preenchem o brinco eletrônico em qualquer aparelho. Antes de comprar equipamento, fale com nossa equipe para confirmar o modelo.',
  },
  {
    q: 'Como funciona a conciliação bancária?',
    a: 'Você importa o extrato do seu banco (arquivo OFX) e o sistema sugere o casamento com as contas a pagar e a receber, sem digitação.',
  },
  {
    q: 'É possível gerenciar múltiplas fazendas?',
    a: 'Sim. O painel central consolida todas as unidades num único dashboard executivo. Você pode filtrar por fazenda ou ver o agregado do grupo.',
  },
  {
    q: 'Quanto tempo leva a implantação?',
    a: 'Depende do tamanho da operação. Você pode começar sozinho no teste de 14 dias, importando o rebanho por planilha, e falar com nossa equipe para combinar a implantação.',
  },
  {
    q: 'O sistema controla notas fiscais?',
    a: 'O sistema registra as notas de entrada e de saída, gera o estoque, as contas a pagar e a receber e a numeração dos documentos de venda. A transmissão à SEFAZ ainda é feita no seu emissor fiscal.',
  },
  {
    q: 'Quanto custa e como funciona o teste grátis?',
    a: 'Você testa 14 dias com todos os módulos, sem cartão de crédito. Depois escolhe o plano que cabe na sua operação (veja a seção Planos). Não há fidelidade.',
  },
  {
    q: 'E se eu quiser cancelar?',
    a: 'Sem fidelidade: você cancela a assinatura quando quiser, pelo próprio sistema, na área de Administração. O acesso segue até o fim do período já pago.',
  },
  {
    q: 'Meus dados estão seguros?',
    a: 'Os dados de cada organização ficam isolados no servidor, e cada usuário só vê o que o perfil dele permite. O bloqueio após tentativas de login erradas e a verificação em duas etapas podem ser ligados pelo administrador.',
  },
  {
    q: 'Posso importar minha planilha de rebanho?',
    a: 'Sim. O cadastro de animais aceita importação por planilha, e você pode começar por ela no período de teste.',
  },
  {
    q: 'Quantos usuários posso ter?',
    a: 'O limite de usuários depende do plano contratado, e cada pessoa recebe um perfil com acesso só às telas de que precisa (por exemplo, vaqueiro, capataz, veterinário ou financeiro).',
  },
  {
    q: 'O sistema cuida da GTA e do romaneio de embarque?',
    a: 'O romaneio de embarque registra os animais, a placa e o número da GTA, barra o embarque para abate de animal em carência e avisa na venda de animal vivo. A emissão da GTA em si continua no órgão de defesa agropecuária do seu estado.',
  },
  {
    q: 'Qual a diferença para controlar em planilha?',
    a: 'Os módulos conversam entre si: uma compra de animais alimenta o rebanho e o financeiro, a pesagem atualiza o ganho de peso do lote, e a venda gera a conta a receber. Você lança uma vez, sem redigitar em outra planilha.',
  },
];
