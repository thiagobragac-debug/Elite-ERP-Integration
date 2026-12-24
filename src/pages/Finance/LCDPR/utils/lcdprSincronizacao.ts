/**
 * Sincronização do LCDPR com o Financeiro (FIN-12).
 *
 * O livro é uma cópia das baixas. Se a baixa é estornada, o título cancelado ou a data corrigida, a cópia
 * não pode ficar como estava. Compara cada lançamento de origem CONTAS_RECEBER, CONTAS_PAGAR ou ADIANTAMENTO
 * com o que o Financeiro diz hoje e classifica em:
 *   - novo: existe no Financeiro e ainda não está no livro;
 *   - igual;
 *   - divergente: data, valor (ou nº do documento) mudou no Financeiro;
 *   - órfão: o livro tem, mas a baixa não existe mais (estornada, título cancelado, adiantamento cancelado).
 * Lançamento MANUAL nunca é tocado. Ao regravar um divergente só se mexe nos campos que vêm do Financeiro
 * (data, valor, documento, tipo do documento): participante, natureza e conta ajustados à mão ficam.
 */
import { concordar } from '../../../../lib/concordar';
import type { Row } from './lcdprMapeamento';
import {
  ORIGEM_ADIANTAMENTO,
  ORIGEM_BARTER_INSUMO,
  ORIGEM_PAGAR,
  ORIGEM_RECEBER,
  ORIGEM_RETENCAO,
} from './lcdprImportacao';

export const ORIGENS_SINCRONIZAVEIS = [
  ORIGEM_RECEBER,
  ORIGEM_PAGAR,
  ORIGEM_ADIANTAMENTO,
  ORIGEM_BARTER_INSUMO,
  ORIGEM_RETENCAO,
];

interface Divergencia {
  id: string;
  descricao: string;
  campos: string[];
  /** valores novos (só os campos que mudaram) */
  patch: Row;
}

export interface PlanoSincronizacao {
  novos: Row[];
  iguais: number;
  divergentes: Divergencia[];
  orfaos: Row[];
}

const dia = (v: unknown) => String(v ?? '').slice(0, 10);
const texto = (v: unknown) => (v === null || v === undefined ? '' : String(v).trim());
// A chave é origem + origem_id (índice único do banco): a receita da venda e a despesa da retenção do comprador
// nascem do mesmo título e só se distinguem pela origem.
const chaveDe = (r: Row) => `${String(r.origem)}:${String(r.origem_id)}`;
const mesmoValor = (a: unknown, b: unknown) =>
  Math.abs((Number(a) || 0) - (Number(b) || 0)) < 0.005;

export const planejarSincronizacao = (p: {
  ano: number;
  /** lançamentos já gravados (de qualquer ano; só os de origem sincronizável contam) */
  existentes: Row[];
  /** o que o Financeiro diz hoje para o ano, montado sem pular os já importados */
  desejados: Row[];
}): PlanoSincronizacao => {
  const existentes = p.existentes.filter(
    (e) => ORIGENS_SINCRONIZAVEIS.includes(String(e.origem)) && e.origem_id
  );
  const porOrigem = new Map<string, Row>(existentes.map((e) => [chaveDe(e), e]));
  const chaves = new Set(p.desejados.map((d) => chaveDe(d)));
  const plano: PlanoSincronizacao = { novos: [], iguais: 0, divergentes: [], orfaos: [] };

  for (const d of p.desejados) {
    const e = porOrigem.get(chaveDe(d));
    if (!e) {
      plano.novos.push(d);
      continue;
    }
    const campos: string[] = [];
    const patch: Row = {};
    if (dia(e.data_lancamento) !== dia(d.data_lancamento)) {
      campos.push('data');
      patch.data_lancamento = d.data_lancamento;
    }
    if (Number(e.ano_calendario) !== Number(d.ano_calendario)) {
      patch.ano_calendario = d.ano_calendario;
    }
    if (!mesmoValor(e.valor, d.valor)) {
      campos.push('valor');
      patch.valor = d.valor;
    }
    if (texto(d.num_documento) && texto(e.num_documento) !== texto(d.num_documento)) {
      campos.push('documento');
      patch.num_documento = d.num_documento;
    }
    if (Number(d.tipo_documento) !== 6 && Number(e.tipo_documento) !== Number(d.tipo_documento)) {
      campos.push('tipo do documento');
      patch.tipo_documento = d.tipo_documento;
    }
    if (campos.length === 0 && Object.keys(patch).length === 0) {
      plano.iguais += 1;
    } else {
      plano.divergentes.push({
        id: String(e.id),
        descricao: String(e.descricao ?? ''),
        campos: campos.length ? campos : ['ano'],
        patch,
      });
    }
  }
  plano.orfaos = existentes.filter(
    (e) => Number(e.ano_calendario) === p.ano && !chaves.has(chaveDe(e))
  );
  return plano;
};

export const planoTemDiferencas = (pl: PlanoSincronizacao): boolean =>
  pl.novos.length > 0 || pl.divergentes.length > 0 || pl.orfaos.length > 0;

/** Frase curta para a faixa da tela. */
export const resumoDoPlano = (pl: PlanoSincronizacao): string => {
  const partes: string[] = [];
  if (pl.orfaos.length) {
    partes.push(concordar(`${pl.orfaos.length} lançamento(s) sem baixa correspondente`));
  }
  if (pl.divergentes.length) {
    partes.push(`${pl.divergentes.length} com data, valor ou documento diferente do Financeiro`);
  }
  if (pl.novos.length) {
    partes.push(concordar(`${pl.novos.length} novo(s) a importar`));
  }
  return partes.length ? partes.join(' · ') : 'O livro está igual ao Financeiro.';
};
