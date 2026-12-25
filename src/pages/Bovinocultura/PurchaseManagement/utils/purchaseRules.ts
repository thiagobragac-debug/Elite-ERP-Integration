import { KG_VIVO_POR_ARROBA } from '../../../../constants/livestock';
/**
 * Regras de negócio puras da compra de animais (sem acesso a banco/React).
 * Mantidas aqui para a tela, o formulário e as ações de linha usarem a mesma conta.
 */

import { decimal, quantia } from '../../../../utils/format';
import {
  categoriasDaEspecie,
  nomeDaCategoria,
  pesagemMinKg,
  temControleDeVermes,
  type PapelNoRebanho,
} from '../../../../constants/especies';
import { concordar, quantos } from '../../../../lib/concordar';
import { validarCpfCnpj } from '../../../../utils/lcdprCadastro';

export type FormaPagamento = 'avista' | 'prazo' | 'entrada_parcelas' | 'troca';

const num = (v: unknown): number => {
  const n = typeof v === 'number' ? v : parseFloat(String(v ?? ''));
  return Number.isFinite(n) ? n : 0;
};

export const round2 = (v: number): number => Math.round((v + Number.EPSILON) * 100) / 100;

/** Interpreta 'YYYY-MM-DD' no calendário local (new Date('YYYY-MM-DD') seria UTC e voltaria 1 dia). */
export const parseLocalDate = (iso: string): Date => {
  const [y, m, d] = iso.split('-').map(Number);
  return new Date(y, (m || 1) - 1, d || 1);
};

export const toISODate = (d: Date): string => {
  const mm = String(d.getMonth() + 1).padStart(2, '0');
  const dd = String(d.getDate()).padStart(2, '0');
  return `${d.getFullYear()}-${mm}-${dd}`;
};

export const addDays = (iso: string, days: number): string => {
  const d = parseLocalDate(iso);
  d.setDate(d.getDate() + days);
  return toISODate(d);
};

export const todayISO = (): string => toISODate(new Date());

interface CustoInput {
  valor_total?: unknown;
  valor_desconto?: unknown;
  valor_frete?: unknown;
  frete_por_conta?: string | null;
  comissao_corretor?: unknown;
}

/** Valor líquido devido ao vendedor dos animais (valor do lote − desconto). */
export const valorLiquidoVendedor = (c: CustoInput): number =>
  Math.max(0, round2(num(c.valor_total) - num(c.valor_desconto)));

/**
 * Custo real de aquisição do lote.
 * Frete só compõe o custo quando é FOB (comprador paga). Em CIF o frete já está
 * embutido no preço do vendedor — somar de novo contava o frete em dobro.
 */
export const custoTotalAquisicao = (c: CustoInput): number => {
  const frete = c.frete_por_conta === 'FOB' ? num(c.valor_frete) : 0;
  return round2(valorLiquidoVendedor(c) + frete + num(c.comissao_corretor));
};

/** Arroba viva = 30 kg de peso vivo (convenção já adotada nesta tela). */
export const KG_POR_ARROBA_VIVA = KG_VIVO_POR_ARROBA;

export interface ParcelaCompra {
  descricao: string;
  valor_total: number;
  data_vencimento: string;
  /** true quando a conta não é devida ao vendedor dos animais (ex.: frete da transportadora). */
  semFornecedor?: boolean;
  /**
   * Nome de quem recebe (transportadora, corretor). Se existir um parceiro cadastrado com esse
   * nome, a conta é vinculada a ele; senão o nome fica só na descrição.
   */
  parceiroNome?: string;
  /** Numeração da parcela do vendedor (a entrada conta como parcela): o servidor grava no título (PCT-15/VIVO-03). */
  parcela_num?: number;
  parcela_total?: number;
}

/**
 * Frete FOB é pago pelo comprador à transportadora (não ao vendedor): vira uma conta a pagar
 * própria, sem fornecedor vinculado, vencendo na chegada (ou na data da compra).
 * Em CIF o frete já está no preço do vendedor e não gera conta.
 */
export const gerarContaFrete = (
  loteId: string,
  nf: string | null,
  input: CustoInput & {
    data_compra: string;
    data_chegada?: string | null;
    transportadora?: string | null;
  }
): ParcelaCompra | null => {
  const frete = round2(num(input.valor_frete));
  if (input.frete_por_conta !== 'FOB' || frete <= 0) {
    return null;
  }
  const transp = (input.transportadora || '').trim();
  return {
    descricao: `${prefixoDescricaoCompra(loteId)}${nf ? ` (NF ${nf})` : ''} - Frete FOB${transp ? ` (${transp})` : ''}`,
    valor_total: frete,
    data_vencimento: input.data_chegada || input.data_compra,
    semFornecedor: true,
    ...(transp ? { parceiroNome: transp } : {}),
  };
};

/**
 * Comissão do corretor/leiloeiro: despesa da compra paga a ele (não ao vendedor), por isso
 * vira conta a pagar própria, sem fornecedor vinculado, vencendo na data da compra.
 * O nome do corretor vai na descrição (não há cadastro de corretor).
 */
export const gerarContaComissao = (
  loteId: string,
  nf: string | null,
  input: { comissao_corretor?: unknown; nome_corretor?: string | null; data_compra: string }
): ParcelaCompra | null => {
  const valor = round2(num(input.comissao_corretor));
  if (valor <= 0) {
    return null;
  }
  const nome = (input.nome_corretor || '').trim();
  return {
    descricao: `${prefixoDescricaoCompra(loteId)}${nf ? ` (NF ${nf})` : ''} - Comissão do corretor${nome ? ` (${nome})` : ''}`,
    valor_total: valor,
    data_vencimento: input.data_compra,
    semFornecedor: true,
    ...(nome ? { parceiroNome: nome } : {}),
  };
};

interface ParcelasInput extends CustoInput {
  forma_pagamento: FormaPagamento | string;
  data_compra: string;
  data_primeiro_vencimento?: string | null;
  valor_entrada?: unknown;
  num_parcelas?: unknown;
  intervalo_parcelas_dias?: unknown;
}

export const prefixoDescricaoCompra = (loteId: string): string =>
  `Compra de animais #${loteId.slice(0, 8).toUpperCase()}`;

/**
 * Gera as parcelas do Contas a Pagar da compra. Retorna lista vazia em "troca de gado"
 * (não há desembolso) ou quando o valor líquido é zero. A soma das parcelas é sempre
 * igual ao valor líquido (a última parcela absorve o arredondamento).
 */
export const gerarParcelasCompra = (
  loteId: string,
  nf: string | null,
  input: ParcelasInput
): ParcelaCompra[] => {
  const liquido = valorLiquidoVendedor(input);
  if (liquido <= 0 || input.forma_pagamento === 'troca') {
    return [];
  }

  const base = `${prefixoDescricaoCompra(loteId)}${nf ? ` (NF ${nf})` : ''}`;

  if (input.forma_pagamento === 'avista') {
    return [
      {
        descricao: `${base} - À vista`,
        valor_total: liquido,
        data_vencimento: input.data_compra,
        parcela_num: 1,
        parcela_total: 1,
      },
    ];
  }

  const primeiro = input.data_primeiro_vencimento || '';
  if (!primeiro) {
    return [];
  }

  if (input.forma_pagamento === 'prazo') {
    return [
      {
        descricao: `${base} - Parcela 1/1`,
        valor_total: liquido,
        data_vencimento: primeiro,
        parcela_num: 1,
        parcela_total: 1,
      },
    ];
  }

  // entrada + parcelas
  const entrada = Math.min(round2(num(input.valor_entrada)), liquido);
  const n = Math.max(1, Math.floor(num(input.num_parcelas)) || 1);
  const intervalo = Math.max(1, Math.floor(num(input.intervalo_parcelas_dias)) || 30);
  const restante = round2(liquido - entrada);
  const out: ParcelaCompra[] = [];
  // A entrada é a parcela 1 quando existe; o total conta entrada + parcelas.
  const temEntrada = entrada > 0;
  const total = (temEntrada ? 1 : 0) + (restante > 0 ? n : 0);

  if (temEntrada) {
    out.push({
      descricao: `${base} - Entrada`,
      valor_total: entrada,
      data_vencimento: input.data_compra,
      parcela_num: 1,
      parcela_total: total,
    });
  }
  if (restante > 0) {
    const cada = Math.floor((restante / n) * 100) / 100;
    let acumulado = 0;
    for (let i = 0; i < n; i++) {
      const valor = i === n - 1 ? round2(restante - acumulado) : cada;
      acumulado = round2(acumulado + valor);
      out.push({
        descricao: `${base} - Parcela ${i + 1}/${n}`,
        valor_total: valor,
        data_vencimento: addDays(primeiro, i * intervalo),
        parcela_num: i + 1 + (temEntrada ? 1 : 0),
        parcela_total: total,
      });
    }
  }
  return out;
};

export interface ValidacaoCompra {
  etapa: 'negociacao' | 'financeiro' | 'destino' | 'desmembramento';
  mensagem: string;
}

/** Validações de negócio da compra. Retorna o primeiro problema encontrado (ou null). */
export const validarCompra = (f: {
  fornecedor_id: string;
  data_compra: string;
  gta_emissao: string;
  gta_validade: string;
  data_chegada: string;
  quantidade_cabecas: string;
  peso_total_kg: string;
  preco_arroba: string;
  valor_total: string;
  valor_desconto: string;
  integracao_financeira: string;
  forma_pagamento: string;
  valor_entrada: string;
  num_parcelas: string;
  data_primeiro_vencimento: string;
  fazenda_destino_id: string;
  placa_veiculo: string;
  data_pesagem?: string;
  /** Forma de negociação: só @ e kg dependem do peso de balança. */
  forma_negociacao?: string;
  /** CPF/CNPJ opcionais de quem será cadastrado na hora (transportadora, corretor). */
  transportadora_doc?: string;
  corretor_doc?: string;
}): ValidacaoCompra | null => {
  for (const [rotulo, doc, etapa] of [
    ['da transportadora', f.transportadora_doc, 'destino'],
    ['do corretor', f.corretor_doc, 'negociacao'],
  ] as const) {
    const msg = validarCpfCnpj(doc);
    if (msg) {
      return { etapa, mensagem: `CPF/CNPJ ${rotulo}: ${msg}` };
    }
  }
  if (!f.fornecedor_id) {
    return { etapa: 'negociacao', mensagem: 'Selecione um fornecedor (Etapa 1).' };
  }
  if (!f.data_compra) {
    return { etapa: 'negociacao', mensagem: 'Informe a data da compra (Etapa 1).' };
  }
  if (f.data_compra > todayISO()) {
    return {
      etapa: 'negociacao',
      mensagem:
        'A data da compra não pode ser futura. Para compra programada, use a previsão de chegada.',
    };
  }
  if (f.gta_emissao && f.gta_validade && f.gta_validade < f.gta_emissao) {
    return { etapa: 'negociacao', mensagem: 'A validade da GTA não pode ser anterior à emissão.' };
  }
  if (f.gta_validade && f.gta_validade < (f.data_chegada || f.data_compra)) {
    return {
      etapa: 'negociacao',
      mensagem:
        'GTA vencida: a validade é anterior à chegada dos animais. Corrija a GTA antes de registrar a compra.',
    };
  }

  const qtd = parseInt(f.quantidade_cabecas);
  if (!qtd || qtd < 1) {
    return {
      etapa: 'financeiro',
      mensagem: 'Informe a quantidade de cabeças (mínimo 1) na Etapa 2.',
    };
  }
  const valor = num(f.valor_total);
  if (valor <= 0) {
    return {
      etapa: 'financeiro',
      mensagem: 'Informe o valor total do lote (maior que zero) na Etapa 2.',
    };
  }
  if (num(f.valor_desconto) > valor) {
    return {
      etapa: 'financeiro',
      mensagem: 'O desconto não pode ser maior que o valor total do lote.',
    };
  }
  const precoDependeDoPeso =
    f.forma_negociacao === undefined ||
    f.forma_negociacao === 'ARROBA' ||
    f.forma_negociacao === 'KG';
  if (precoDependeDoPeso && num(f.preco_arroba) > 0 && num(f.peso_total_kg) <= 0) {
    return {
      etapa: 'financeiro',
      mensagem: 'Para usar o preço por @ informe também o peso total da balança.',
    };
  }

  if (f.integracao_financeira === 'new') {
    // Forma vazia gerava a compra SEM nenhuma conta a pagar (e o comprador achava que tinha gerado).
    if (!['avista', 'prazo', 'entrada_parcelas', 'troca'].includes(f.forma_pagamento)) {
      return { etapa: 'financeiro', mensagem: 'Escolha a forma de pagamento (Etapa 2).' };
    }
    if (
      (f.forma_pagamento === 'prazo' || f.forma_pagamento === 'entrada_parcelas') &&
      !f.data_primeiro_vencimento
    ) {
      return { etapa: 'financeiro', mensagem: 'Informe a data do 1º vencimento (Etapa 2).' };
    }
    if (f.forma_pagamento === 'entrada_parcelas') {
      const liquido = valor - num(f.valor_desconto);
      const entrada = num(f.valor_entrada);
      if (entrada < 0 || entrada >= liquido) {
        return {
          etapa: 'financeiro',
          mensagem:
            'A entrada deve ser maior ou igual a zero e menor que o valor líquido da compra.',
        };
      }
      const n = parseInt(f.num_parcelas);
      if (!n || n < 1 || n > 120) {
        return { etapa: 'financeiro', mensagem: 'Número de parcelas inválido (1 a 120).' };
      }
    }
  }

  if (!f.fazenda_destino_id) {
    return { etapa: 'destino', mensagem: 'Selecione a fazenda de destino (Etapa 3).' };
  }
  if (f.placa_veiculo && !/^[A-Z]{3}-?[0-9][A-Z0-9][0-9]{2}$/.test(f.placa_veiculo.trim())) {
    return { etapa: 'destino', mensagem: 'Placa inválida. Use o formato ABC-1234 ou ABC1D23.' };
  }
  if (f.data_pesagem && f.data_pesagem > todayISO()) {
    return { etapa: 'destino', mensagem: 'A data da pesagem não pode ser futura.' };
  }
  if (f.data_pesagem && f.data_pesagem < f.data_compra) {
    return {
      etapa: 'destino',
      mensagem: 'A data da pesagem não pode ser anterior à data da compra.',
    };
  }
  return null;
};

// ─────────────────────────────────────────────────────────────
// Entrada dos animais (sexo, pesos, brincos) — mesma regra da tela e do teste
// ─────────────────────────────────────────────────────────────

/** Faixa de peso aceita pelo banco (CHECK chk_pesagens_peso_faixa). */
export const PESO_MAX_KG = 1500;

export const pesoNaFaixa = (kg: number, especieId?: string | null): boolean =>
  kg >= pesagemMinKg(especieId) && kg <= PESO_MAX_KG;

/**
 * Status enviado na compra. O servidor (rpc_registrar_compra_animais) grava A_CHEGAR enquanto a carga não chega
 * (V-12) e só passa para QUARENTENA/ATIVO na chegada: gado na estrada não é rebanho nem quarentena.
 */
export const STATUS_INICIAL_ANIMAL_COMPRA = 'QUARENTENA';

/** Texto do resumo da etapa 4: mostra o status REAL gravado e explica o porquê. */
export const descricaoStatusInicial = (
  exigeQuarentena: boolean,
  diasQuarentena: number | string | null | undefined
): { valor: string; explicacao: string } => {
  const dias = Math.floor(num(diasQuarentena)) || 14;
  return {
    valor: 'A CHEGAR',
    explicacao: exigeQuarentena
      ? concordar(
          `Fora do rebanho até a chegada; depois dela, ${dias} dia(s) em quarentena e liberação automática (ATIVO) no fim do prazo.`
        )
      : 'Fora do rebanho até a chegada: ao registrar a chegada da compra os animais viram ATIVO.',
  };
};

/** Só lotes Ativos/Pendentes recebem animais (Finalizado/Arquivado não). */
export const loteAceitaAnimais = (status: string | null | undefined): boolean =>
  ['ATIVO', 'PENDENTE'].includes(String(status || 'ATIVO').toUpperCase());

/** Fim da quarentena sanitária: chegada + dias (ISO) — null sem chegada. */
export const quarentenaAte = (
  dataChegada: string | null | undefined,
  dias: number | string | null | undefined
): string | null => {
  if (!dataChegada) {
    return null;
  }
  const d = Math.floor(num(dias)) || 14;
  return addDays(dataChegada.slice(0, 10), d);
};

/** Peso total na chegada a partir do que o usuário digitou (total do lote ou média por cabeça). */
export const pesoTotalDeChegada = (
  modo: 'total' | 'medio',
  valor: unknown,
  quantidade: number
): number | null => {
  const v = num(valor);
  if (v <= 0 || quantidade < 1) {
    return null;
  }
  return round2(modo === 'medio' ? v * quantidade : v);
};

/** Quebra de transporte: perda de peso entre a balança da compra e a chegada. Negativa = ganho. */
export const calcularQuebraTransporte = (
  pesoCompraKg: unknown,
  pesoChegadaKg: unknown
): { quebraKg: number; quebraPct: number } | null => {
  const compra = num(pesoCompraKg);
  const chegada = num(pesoChegadaKg);
  if (compra <= 0 || chegada <= 0) {
    return null;
  }
  return {
    quebraKg: round2(compra - chegada),
    quebraPct: round2(((compra - chegada) / compra) * 100),
  };
};

/** Distribui machos/fêmeas por animal (índice 0..qtd-1: primeiro os machos). */
export const distribuirSexo = (
  quantidade: number,
  machos: unknown,
  femeas: unknown
): { ok: true; sexos: ('M' | 'F')[] } | { ok: false; mensagem: string } => {
  const m = Math.floor(num(machos));
  const f = Math.floor(num(femeas));
  if (m < 0 || f < 0) {
    return { ok: false, mensagem: 'Machos e fêmeas não podem ser negativos.' };
  }
  if (m + f !== quantidade) {
    return {
      ok: false,
      mensagem: `Informe quantos são machos e quantos são fêmeas: a soma (${m + f}) precisa ser igual às ${quantos(quantidade, 'cabeça', 'cabeças')} da compra.`,
    };
  }
  return {
    ok: true,
    sexos: [...Array(m).fill('M'), ...Array(f).fill('F')] as ('M' | 'F')[],
  };
};

interface LinhaGrid {
  brinco: string;
  rfid: string;
  sexo: string;
  peso: string;
}

/**
 * Valida a entrada dos animais (etapa 4) antes de gravar qualquer coisa.
 * Lote fechado: exige a divisão machos/fêmeas. Digitação rápida: todas as linhas
 * identificadas, sexo M/F, brincos e RFIDs sem repetição, pesos dentro da faixa.
 */
export const validarEntradaAnimais = (f: {
  desm_mode: string;
  quantidade_cabecas: string;
  qtd_machos: string;
  qtd_femeas: string;
  qtd_castrados?: string;
  animais_grid: LinhaGrid[];
  peso_total_kg: string;
  especie_id?: string | null;
}): ValidacaoCompra | null => {
  const qtd = parseInt(f.quantidade_cabecas) || 0;
  const etapa = 'desmembramento' as const;
  const minimo = quantia(pesagemMinKg(f.especie_id));

  if (f.desm_mode === 'excel') {
    return {
      etapa,
      mensagem:
        'Importação por planilha na compra ainda não está disponível. Use "Lote Fechado (Média)" ou "Digitação Rápida" (para planilhas, use Animais > Importar rebanho).',
    };
  }

  if (f.desm_mode === 'media') {
    const d = distribuirSexo(qtd, f.qtd_machos, f.qtd_femeas);
    if (!d.ok) {
      return { etapa, mensagem: d.mensagem };
    }
    const castrados = num(f.qtd_castrados);
    if (castrados < 0 || castrados > num(f.qtd_machos)) {
      return { etapa, mensagem: 'Os castrados não podem passar da quantidade de machos.' };
    }
    const peso = num(f.peso_total_kg);
    if (peso > 0 && !pesoNaFaixa(peso / qtd, f.especie_id)) {
      return {
        etapa,
        mensagem: `Peso médio de ${decimal(peso / qtd, 1)} kg por cabeça fora da faixa aceita (${minimo} a ${PESO_MAX_KG} kg). Confira o peso total e a quantidade.`,
      };
    }
    return null;
  }

  if (f.desm_mode === 'grid') {
    const linhas = f.animais_grid.filter((a) => a.brinco.trim());
    if (linhas.length !== qtd) {
      return {
        etapa,
        mensagem: `Você informou ${quantos(qtd, 'cabeça', 'cabeças')} na Etapa 2, mas identificou ${linhas.length} na grid. Complete todas as linhas (ou use "Lote Fechado").`,
      };
    }
    const brincos = linhas.map((a) => a.brinco.trim());
    const dup = brincos.filter((b, i) => brincos.indexOf(b) !== i);
    if (dup.length > 0) {
      return {
        etapa,
        mensagem: `Brincos repetidos na grid: ${Array.from(new Set(dup)).slice(0, 5).join(', ')}.`,
      };
    }
    const rfids = linhas.map((a) => a.rfid.trim()).filter(Boolean);
    const dupRfid = rfids.filter((b, i) => rfids.indexOf(b) !== i);
    if (dupRfid.length > 0) {
      return {
        etapa,
        mensagem: `RFIDs repetidos na grid: ${Array.from(new Set(dupRfid)).slice(0, 5).join(', ')}.`,
      };
    }
    const semSexo = linhas.find((a) => a.sexo !== 'M' && a.sexo !== 'F');
    if (semSexo) {
      return { etapa, mensagem: `Informe o sexo (M ou F) do brinco ${semSexo.brinco.trim()}.` };
    }
    const pesoInvalido = linhas.find((a) => a.peso && !(parseFloat(a.peso) > 0));
    if (pesoInvalido) {
      return { etapa, mensagem: `Peso inválido para o brinco ${pesoInvalido.brinco.trim()}.` };
    }
    const pesoForaFaixa = linhas.find(
      (a) => a.peso && !pesoNaFaixa(parseFloat(a.peso), f.especie_id)
    );
    if (pesoForaFaixa) {
      return {
        etapa,
        mensagem: `Peso de ${quantia(pesoForaFaixa.peso)} kg do brinco ${pesoForaFaixa.brinco.trim()} fora da faixa aceita (${minimo} a ${PESO_MAX_KG} kg).`,
      };
    }
  }
  return null;
};

/**
 * Compara a soma dos pesos individuais da grid com o peso total da balança.
 * Devolve a diferença percentual (positiva = grid maior) ou null quando não dá para comparar
 * (sem peso total, ou nem todas as linhas têm peso).
 */
export const divergenciaPesoGrid = (
  linhas: { peso: string }[],
  pesoTotalKg: unknown
): { somaKg: number; diffPct: number } | null => {
  const total = num(pesoTotalKg);
  const comPeso = linhas.filter((l) => num(l.peso) > 0);
  if (total <= 0 || linhas.length === 0 || comPeso.length !== linhas.length) {
    return null;
  }
  const soma = round2(comPeso.reduce((acc, l) => acc + num(l.peso), 0));
  return { somaKg: soma, diffPct: round2(((soma - total) / total) * 100) };
};

/**
 * Edição de compra: com animais ou contas já gerados, alterar quantidade/valores/NF/fornecedor
 * desacopla animais, contas a pagar e nota. Só observação, transporte, GTA e previsão podem mudar.
 */
export const edicaoBloqueiaFinanceiro = (vinculos: { animais: number; contas: number }): boolean =>
  vinculos.animais > 0 || vinculos.contas > 0;

// ── Forma de negociação ──────────────────────────────────────────────────────

/** Como o preço foi combinado. TOTAL = valor fechado digitado direto. */
export type FormaNegociacao = 'ARROBA' | 'KG' | 'CABECA' | 'TOTAL';

export const FORMA_NEGOCIACAO_LABEL: Record<FormaNegociacao, string> = {
  ARROBA: 'Por @ viva',
  KG: 'Por kg vivo',
  CABECA: 'Por cabeça',
  TOTAL: 'Valor fechado',
};

export const PRECO_NEGOCIACAO_LABEL: Record<FormaNegociacao, string> = {
  ARROBA: 'Preço negociado por @ (R$)',
  KG: 'Preço negociado por kg (R$)',
  CABECA: 'Preço negociado por cabeça (R$)',
  TOTAL: 'Preço por @ (R$) — referência',
};

/**
 * Valor do lote a partir do preço combinado. Devolve null quando falta o dado da forma escolhida
 * (peso para @/kg, cabeças para "por cabeça") ou quando a forma é valor fechado.
 */
export const valorPelaNegociacao = (
  forma: FormaNegociacao,
  preco: unknown,
  base: { cabecas?: unknown; pesoKg?: unknown }
): number | null => {
  const p = num(preco);
  if (p <= 0 || forma === 'TOTAL') {
    return null;
  }
  if (forma === 'CABECA') {
    const cab = Math.floor(num(base.cabecas));
    return cab > 0 ? round2(p * cab) : null;
  }
  const kg = num(base.pesoKg);
  if (kg <= 0) {
    return null;
  }
  return forma === 'KG' ? round2(p * kg) : round2((p * kg) / KG_POR_ARROBA_VIVA);
};

/** Preço por @ viva equivalente ao valor do lote (o que fica gravado em preco_arroba). */
export const precoArrobaEquivalente = (valorTotal: unknown, pesoKg: unknown): number | null => {
  const v = num(valorTotal);
  const kg = num(pesoKg);
  return v > 0 && kg > 0 ? round2(v / (kg / KG_POR_ARROBA_VIVA)) : null;
};

// ── Idade e categoria dos animais comprados ──────────────────────────────────

/**
 * Idade típica (meses) da categoria predominante: o meio da faixa mostrada no seletor.
 * "Misto" (ou vazio) não tem idade típica: o comprador informa, ou a idade fica desconhecida.
 */
export const IDADE_PADRAO_CATEGORIA: Record<string, number> = {
  Bezerro: 8,
  Novilha: 18,
  Garrote: 18,
  Boi: 30,
  Vaca: 48,
  Touro: 48,
  Búfalo: 30,
  Búfala: 48,
};

export const idadePadraoMeses = (categoria: string | null | undefined): number | null =>
  IDADE_PADRAO_CATEGORIA[String(categoria || '')] ?? null;

/** Data de nascimento estimada: data da compra menos a idade em meses (null se não der). */
export const nascimentoEstimado = (dataCompraISO: string, idadeMeses: unknown): string | null => {
  const meses = Math.floor(num(idadeMeses));
  if (!dataCompraISO || meses <= 0 || meses > 360) {
    return null;
  }
  const d = parseLocalDate(dataCompraISO);
  if (Number.isNaN(d.getTime())) {
    return null;
  }
  const dia = d.getDate();
  d.setDate(1);
  d.setMonth(d.getMonth() - meses);
  // 31/03 menos 1 mês não vira 03/03: fica no último dia do mês de destino.
  const ultimoDia = new Date(d.getFullYear(), d.getMonth() + 1, 0).getDate();
  d.setDate(Math.min(dia, ultimoDia));
  return toISODate(d);
};

/** Categoria "macho" do seletor da compra e a equivalente para fêmea (e vice-versa). */
const CATEGORIA_FEMEA: Record<string, string> = {
  Bezerro: 'Bezerra',
  Garrote: 'Novilha',
  Boi: 'Novilha',
  Touro: 'Vaca',
  Búfalo: 'Novilha',
  Potro: 'Potra',
  Cavalo: 'Égua',
  Garanhão: 'Égua',
};
const CATEGORIA_MACHO: Record<string, string> = {
  Bezerra: 'Bezerro',
  Novilha: 'Garrote',
  Vaca: 'Boi',
  Búfala: 'Búfalo',
  Potra: 'Potro',
  Égua: 'Cavalo',
};

/** Categorias do seletor da compra na criação aberta. A faixa de idade só aparece onde a sugestão existe. */
export const categoriasDaCompra = (
  especieId?: string | null
): { valor: string; rotulo: string }[] => {
  const matriz = nomeDaCategoria('matriz', especieId) ?? '';
  const adulto = nomeDaCategoria('adulto', especieId);
  const opcoes =
    adulto && !temControleDeVermes(especieId)
      ? [
          ['Bezerro', '0–12m'],
          ['Novilha', '13–24m'],
          ['Garrote', '13–24m'],
          [adulto, '25–36m'],
          [matriz, '> 36m'],
          ['Touro', '> 36m'],
        ].map(([valor, faixa]) => ({ valor, rotulo: `${valor} (${faixa})` }))
      : [...new Set(categoriasDaEspecie(especieId).map((c) => c.nome))].map((nome) => ({
          valor: nome,
          rotulo: nome,
        }));
  return [...opcoes, { valor: 'Misto', rotulo: 'Misto' }];
};

/** Ovinos e caprinos: a categoria escolhida, trocada pela do outro sexo quando ela não serve. */
const categoriaNoOutroSexo = (
  categoria: string,
  sexo: string,
  especieId?: string | null
): string => {
  const papeis = categoriasDaEspecie(especieId)
    .filter((c) => c.nome === categoria)
    .map((c) => c.papel);
  const tem = (...p: PapelNoRebanho[]) => papeis.some((x) => p.includes(x));
  const nome = (p: PapelNoRebanho) => nomeDaCategoria(p, especieId) ?? categoria;
  if (sexo === 'F') {
    return tem('cria_macho')
      ? nome('cria_femea')
      : tem('jovem_inteiro', 'jovem_castrado')
        ? nome('jovem_femea')
        : tem('reprodutor', 'adulto')
          ? nome('matriz')
          : categoria;
  }
  if (sexo === 'M') {
    return tem('cria_femea')
      ? nome('cria_macho')
      : tem('jovem_femea')
        ? nome('jovem_inteiro')
        : tem('matriz')
          ? nome('adulto')
          : categoria;
  }
  return categoria;
};

/**
 * Categoria gravada no animal quando a idade NÃO é conhecida: a "predominante" da compra,
 * trocada pela equivalente do outro sexo (fêmea não fica "Garrote", macho não fica "Novilha").
 * "Misto" não é categoria de animal: devolve null.
 */
export const categoriaDoAnimalComprado = (
  predominante: string | null | undefined,
  sexo: string | null | undefined,
  especieId?: string | null
): string | null => {
  const cat = String(predominante || '').trim();
  if (!cat || cat === 'Misto') {
    return null;
  }
  const s = String(sexo || '').toUpperCase();
  if (temControleDeVermes(especieId)) {
    return categoriaNoOutroSexo(cat, s, especieId);
  }
  if (s === 'F') {
    return cat === 'Touro' ? nomeDaCategoria('matriz', especieId) : (CATEGORIA_FEMEA[cat] ?? cat);
  }
  if (s === 'M') {
    return CATEGORIA_MACHO[cat] ?? cat;
  }
  return cat;
};

// ── Acerto da compra pelo peso de chegada (PCT-18, CPA-02) ───────────────────

/** De que peso o valor da compra sai: balança do vendedor, balança da fazenda ou origem com quebra combinada. */
export type BasePeso = 'ORIGEM' | 'DESTINO' | 'ORIGEM_COM_QUEBRA';
export type MorteTransportePor = 'COMPRADOR' | 'VENDEDOR';

export const BASE_PESO_LABEL: Record<BasePeso, string> = {
  ORIGEM: 'Peso de origem (balança do vendedor)',
  DESTINO: 'Peso de chegada (balança da fazenda)',
  ORIGEM_COM_QUEBRA: 'Peso de origem com quebra combinada',
};

export interface EntradaAcertoChegada {
  forma: FormaNegociacao | null;
  /** Preço combinado: R$/@ viva (ARROBA) ou R$/kg (KG). */
  precoNegociado: number | null;
  /** R$/@ viva equivalente gravado na compra (usado quando o preço digitado não foi guardado). */
  precoArroba: number | null;
  basePeso: BasePeso;
  quebraCombinadaPct: number | null;
  morteTransportePor: MorteTransportePor;
  /** Valor da compra no registro (antes do acerto). */
  valorOriginal: number;
  cabecasCompradas: number;
  pesoOrigemKg: number;
  /** Peso total dos que chegaram vivos (null = não pesou). */
  pesoChegadaKg: number | null;
  mortos: number;
}

/**
 * Valor final da compra na chegada. Espelha rpc_concluir_compra_animais: devolve null quando nada muda
 * (base de origem e sem morte por conta do vendedor) ou quando falta dado para recalcular.
 */
export const valorFinalNaChegada = (e: EntradaAcertoChegada): number | null => {
  const vivos = e.cabecasCompradas - e.mortos;
  if (e.basePeso === 'ORIGEM' && !(e.morteTransportePor === 'VENDEDOR' && e.mortos > 0)) {
    return null;
  }
  const precoKg =
    e.forma === 'KG'
      ? (e.precoNegociado ?? (e.precoArroba ?? 0) / KG_POR_ARROBA_VIVA)
      : e.forma === 'ARROBA'
        ? (e.precoNegociado ?? e.precoArroba ?? 0) / KG_POR_ARROBA_VIVA
        : 0;
  let cheio: number;
  if (e.basePeso === 'DESTINO') {
    if (!e.pesoChegadaKg || vivos <= 0 || precoKg <= 0) {
      return null;
    }
    cheio = precoKg * (e.pesoChegadaKg / vivos) * e.cabecasCompradas;
  } else if (e.basePeso === 'ORIGEM_COM_QUEBRA') {
    if (precoKg <= 0 || e.pesoOrigemKg <= 0) {
      return null;
    }
    cheio = precoKg * e.pesoOrigemKg * (1 - (e.quebraCombinadaPct ?? 0) / 100);
  } else {
    cheio = e.valorOriginal;
  }
  if (e.morteTransportePor === 'VENDEDOR' && e.mortos > 0 && e.cabecasCompradas > 0) {
    return round2((cheio * vivos) / e.cabecasCompradas);
  }
  return round2(cheio);
};

/** Quebra fora da faixa esperada pede confirmação do peso (VIVO-02): ganho de peso ou perda acima de 10%. */
export const QUEBRA_ESPERADA = { min: 2, max: 8 } as const;
export const quebraPedeConfirmacao = (quebraPct: number | null | undefined): boolean =>
  typeof quebraPct === 'number' && (quebraPct < 0 || quebraPct > 10);

/**
 * Rateio do custo de aquisição do lote entre os animais (CPA-03).
 * Comprando por arroba ou por kg, o animal mais pesado custou mais: o custo de cada um
 * é proporcional ao seu peso. Sem peso de todos os animais, ou em compra por cabeça/total,
 * o rateio é igual. Arredonda a 2 casas e joga a diferença de centavos no animal de maior custo,
 * para a soma bater exatamente com o custo do lote.
 */
export const ratearCustoPorAnimal = (
  custoTotal: number,
  pesos: Array<number | null | undefined>,
  forma: FormaNegociacao | string
): number[] => {
  const n = pesos.length;
  if (n === 0 || !(custoTotal > 0)) {
    return pesos.map(() => 0);
  }
  const p = pesos.map((w) => (Number.isFinite(Number(w)) ? Number(w) : 0));
  const somaPesos = p.reduce((s, w) => s + w, 0);
  const porPeso = (forma === 'ARROBA' || forma === 'KG') && p.every((w) => w > 0) && somaPesos > 0;
  const bruto = p.map((w) => (porPeso ? (custoTotal * w) / somaPesos : custoTotal / n));
  const arred = bruto.map(round2);
  const dif = round2(round2(custoTotal) - arred.reduce((s, v) => s + v, 0));
  if (dif !== 0) {
    let iMax = 0;
    arred.forEach((v, i) => {
      if (v > arred[iMax]) {
        iMax = i;
      }
    });
    arred[iMax] = round2(arred[iMax] + dif);
  }
  return arred;
};

// ── Compra rápida (V-13) ──────────────────────────────────────────────────────

const SO_MACHOS = [
  'Garrote',
  'Boi',
  'Touro',
  'Búfalo',
  'Cavalo',
  'Garanhão',
  'Borrego',
  'Carneiro',
  'Bodete',
  'Bode',
  'Capão',
];
const SO_FEMEAS = [
  'Novilha',
  'Vaca',
  'Búfala',
  'Égua',
  'Potra',
  'Cordeira',
  'Borrega',
  'Ovelha',
  'Cabrita',
  'Marrã',
  'Cabra',
];

type SexoDaRapida = {
  quantidade_cabecas: string;
  categoria_predominante: string;
  qtd_machos: string;
  qtd_femeas: string;
};

/** Machos que a categoria já responde: boi é tudo macho, vaca é tudo fêmea; bezerro precisa perguntar. */
const machosPelaCategoria = (f: SexoDaRapida): string =>
  SO_FEMEAS.includes(f.categoria_predominante)
    ? '0'
    : SO_MACHOS.includes(f.categoria_predominante) && f.quantidade_cabecas !== ''
      ? f.quantidade_cabecas
      : '';

/**
 * Na rápida só se pergunta quantos são machos: o resto entra como fêmea. A categoria sugere o número
 * enquanto a pessoa não digitou outro.
 */
export const dividirSexoNaRapida = <T extends SexoDaRapida>(
  antes: T,
  mudanca: Partial<SexoDaRapida>
): T => {
  const f = { ...antes, ...mudanca };
  const digitou = antes.qtd_machos !== '' && antes.qtd_machos !== machosPelaCategoria(antes);
  if (mudanca.qtd_machos === undefined && !digitou) {
    f.qtd_machos = machosPelaCategoria(f);
  }
  const total = parseInt(f.quantidade_cabecas) || 0;
  f.qtd_femeas =
    f.qtd_machos === '' || !total ? '' : String(Math.max(0, total - (parseInt(f.qtd_machos) || 0)));
  return f;
};

/** Falta algo que está à vista na compra rápida? (se não, o erro está em "Mais detalhes") */
export const faltaCampoDaRapida = (
  f: SexoDaRapida & {
    fornecedor_id: string;
    data_compra: string;
    valor_total: string;
    desm_mode: string;
    integracao_financeira: string;
    forma_pagamento: string;
    data_primeiro_vencimento: string;
  }
): boolean =>
  !f.fornecedor_id ||
  !f.data_compra ||
  !(parseInt(f.quantidade_cabecas) > 0) ||
  !(num(f.valor_total) > 0) ||
  (f.desm_mode === 'media' &&
    num(f.qtd_machos) + num(f.qtd_femeas) !== parseInt(f.quantidade_cabecas)) ||
  (f.desm_mode === 'media' && f.qtd_machos === '') ||
  (f.integracao_financeira === 'new' &&
    ['prazo', 'entrada_parcelas'].includes(f.forma_pagamento) &&
    !f.data_primeiro_vencimento);

/** A compra rápida não tem etapas: tira "(Etapa 2)" e parecidos da mensagem. */
export const semNumeroDaEtapa = (mensagem: string): string =>
  mensagem.replace(/\s*\(Etapa \d\)/gi, '').replace(/ na Etapa \d/gi, '');
