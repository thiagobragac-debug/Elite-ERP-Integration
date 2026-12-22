/** BOV-B-10: mesma regra de `cancelar_protocolo_reprodutivo` (migration 20270421540003). */
export interface EtapaDeImplante {
  nome_etapa?: string | null;
  instrucao?: string | null;
  farmacos?: unknown;
  tipo_acao?: string | null;
  status?: string | null;
  dia_relativo: number;
}

const IMPLANTE = /implante|dispositivo|progesterona|\bP4\b/i;
const RETIRADA = /retir|remo[cç]/i;

const texto = (...partes: unknown[]) => partes.filter(Boolean).join(' ');

/** Há implante/dispositivo colocado (etapa realizada) e ainda sem retirada realizada? */
export function temImplanteNoCorpo(etapas: EtapaDeImplante[]): boolean {
  return etapas.some((i) => {
    if (i.status !== 'realizada' || i.tipo_acao !== 'farmaco') {
      return false;
    }
    const descricao = texto(i.nome_etapa, i.instrucao);
    // etapa cujo NOME é de retirada não é colocação
    if (RETIRADA.test(i.nome_etapa ?? '')) {
      return false;
    }
    if (!IMPLANTE.test(texto(descricao, i.farmacos ? JSON.stringify(i.farmacos) : ''))) {
      return false;
    }
    return !etapas.some(
      (r) =>
        r.status === 'realizada' &&
        r.dia_relativo > i.dia_relativo &&
        RETIRADA.test(texto(r.nome_etapa, r.instrucao))
    );
  });
}
