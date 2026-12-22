/** FIN-14: regras puras da conta recorrente e da prorrogação (o servidor confere de novo). */

export type UnidadeRecorrencia = 'DIA' | 'SEMANA' | 'MES';

export interface RecorrenciaForm {
  descricao: string;
  valor: string;
  inicio: string;
  fim: string;
  unidade: UnidadeRecorrencia;
  intervalo: string;
  reajuste_pct: string;
  reajuste_meses: string;
  fazenda_id: string;
  fornecedor_id: string;
  categoria_id: string;
}

const numero = (t: string) => Number(String(t || '').replace(',', '.'));

export function validarRecorrencia(f: RecorrenciaForm, hoje: string, nova: boolean): string[] {
  const erros: string[] = [];
  if (!f.descricao.trim()) {
    erros.push('Informe a descrição.');
  }
  if (!(numero(f.valor) > 0)) {
    erros.push('Informe um valor maior que zero.');
  }
  if (!f.fazenda_id) {
    erros.push('Selecione a fazenda.');
  }
  if (!f.inicio) {
    erros.push('Informe o primeiro vencimento.');
  } else if (nova) {
    const limite = new Date(`${hoje}T00:00:00Z`);
    limite.setUTCDate(limite.getUTCDate() - 31);
    if (f.inicio < limite.toISOString().slice(0, 10)) {
      erros.push('O primeiro vencimento não pode ter mais de 31 dias de atraso.');
    }
  }
  if (f.fim && f.fim < f.inicio) {
    erros.push('A data final não pode ser antes do primeiro vencimento.');
  }
  const intervalo = numero(f.intervalo);
  if (!Number.isInteger(intervalo) || intervalo < 1 || intervalo > 365) {
    erros.push('O intervalo deve ser um número inteiro de 1 a 365.');
  }
  const pct = numero(f.reajuste_pct || '0');
  if (!(pct >= -50 && pct <= 100)) {
    erros.push('O reajuste deve ficar entre -50% e 100%.');
  }
  return erros;
}

const UNIDADES: Record<UnidadeRecorrencia, [string, string]> = {
  DIA: ['Todo dia', 'dias'],
  SEMANA: ['Toda semana', 'semanas'],
  MES: ['Todo mês', 'meses'],
};

export function descreverPeriodo(unidade: UnidadeRecorrencia, intervalo: number): string {
  const [um, varios] = UNIDADES[unidade];
  return intervalo === 1 ? um : `A cada ${intervalo} ${varios}`;
}

/** Mensagem do que impede a prorrogação, ou null. */
export function validarProrrogacao(
  vencimentoAtual: string,
  novo: string,
  motivo: string,
  juros: number
): string | null {
  if (!novo || novo <= vencimentoAtual.slice(0, 10)) {
    return 'O novo vencimento precisa ser depois do atual.';
  }
  if (!(juros >= 0)) {
    return 'Juros não pode ser negativo.';
  }
  if (motivo.trim().length < 10) {
    return 'Informe o motivo da prorrogação (mínimo de 10 letras).';
  }
  return null;
}
