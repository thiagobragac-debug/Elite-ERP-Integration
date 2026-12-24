/** Dados do romaneio que decidem a nota do gado (ROM-05). */
export interface RomaneioDaNota {
  status?: string | null;
  tipo_destino?: string | null;
  acerto_data?: string | null;
  valor_bruto?: number | string | null;
  valor_bonificacoes?: number | string | null;
  valor_funrural?: number | string | null;
  valor_estimado?: number | string | null;
}

export interface NotaJaEmitida {
  valor_total?: number | string | null;
  funrural_retido?: number | string | null;
}

export type NotaDoRomaneio =
  | { tipo: 'EMBARQUE' | 'ACERTO' | 'COMPLEMENTO'; valor: number; funrural: number }
  | { tipo: 'NENHUMA'; motivo: string };

const n = (v: unknown) => Number(v) || 0;
const centavos = (v: number) => Math.round(v * 100) / 100;

/**
 * Que nota cabe agora neste romaneio: no embarque sai pelo valor estimado; depois do acerto, pelo valor da venda
 * (bruto + bonificações); se já saiu uma nota menor, só o complemento. O servidor confere as mesmas regras.
 */
export function notaDoRomaneio(rom: RomaneioDaNota, emitidas: NotaJaEmitida[]): NotaDoRomaneio {
  if (!['VENDA', 'ABATE'].includes(String(rom.tipo_destino || ''))) {
    return { tipo: 'NENHUMA', motivo: 'Só romaneio de venda ou abate tem nota de saída.' };
  }
  if (['Cancelado', 'Rascunho'].includes(String(rom.status || ''))) {
    return { tipo: 'NENHUMA', motivo: 'O romaneio está cancelado ou ainda não embarcou.' };
  }
  const acertado = !!rom.acerto_data && n(rom.valor_bruto) > 0;
  const base = acertado ? n(rom.valor_bruto) + n(rom.valor_bonificacoes) : n(rom.valor_estimado);
  if (!(base > 0)) {
    return {
      tipo: 'NENHUMA',
      motivo: 'O romaneio está sem valor: informe o preço no romaneio ou faça o acerto.',
    };
  }
  const funruralTotal = acertado ? n(rom.valor_funrural) : 0;
  if (emitidas.length === 0) {
    return {
      tipo: acertado ? 'ACERTO' : 'EMBARQUE',
      valor: centavos(base),
      funrural: centavos(funruralTotal),
    };
  }
  const falta = centavos(base - emitidas.reduce((s, e) => s + n(e.valor_total), 0));
  if (!acertado || falta <= 0.05) {
    return { tipo: 'NENHUMA', motivo: 'O romaneio já tem nota de saída.' };
  }
  const retido = emitidas.reduce((s, e) => s + n(e.funrural_retido), 0);
  return {
    tipo: 'COMPLEMENTO',
    valor: falta,
    funrural: Math.min(falta, Math.max(0, centavos(funruralTotal - retido))),
  };
}

export const ROTULO_NOTA_ROMANEIO: Record<'EMBARQUE' | 'ACERTO' | 'COMPLEMENTO', string> = {
  EMBARQUE: 'valor estimado, no embarque',
  ACERTO: 'valor do acerto',
  COMPLEMENTO: 'complemento após o acerto',
};
