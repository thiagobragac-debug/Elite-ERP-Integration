/**
 * Posição dos adiantamentos numa data, para o contador (empresas PJ / conferência).
 * Cliente = adiantamento recebido (obrigação com o cliente); fornecedor = adiantamento pago (direito).
 * Saldo na data = valor (se já existia) - compensações feitas até a data e não estornadas.
 * Adiantamento cancelado não entra (foi desfeito no extrato).
 */
export interface AdiantamentoPos {
  id: string;
  tipo: 'CLIENTE' | 'FORNECEDOR';
  origem: string;
  valor: number | string;
  data: string;
  status: string;
  descricao?: string | null;
  parceiro?: { nome?: string | null; cnpj_cpf?: string | null } | null;
}

export interface CompensacaoPos {
  adiantamento_id: string;
  valor: number | string;
  data: string;
  estornada: boolean;
}

export interface LinhaPosicao {
  Tipo: string;
  Parceiro: string;
  Documento: string;
  Data: string;
  Origem: string;
  Descricao: string;
  Valor: number;
  Compensado_ate_a_data: number;
  Saldo_na_data: number;
  Conta_contabil: string;
}

const r2 = (n: number) => Math.round(n * 100) / 100;

export function montarPosicaoAdiantamentos(p: {
  adiantamentos: AdiantamentoPos[];
  compensacoes: CompensacaoPos[];
  ate: string;
  contaClientes?: string | null;
  contaFornecedores?: string | null;
}): { linhas: LinhaPosicao[]; totalClientes: number; totalFornecedores: number } {
  const comp = new Map<string, number>();
  p.compensacoes.forEach((c) => {
    if (!c.estornada && c.data <= p.ate) {
      comp.set(c.adiantamento_id, (comp.get(c.adiantamento_id) || 0) + Number(c.valor || 0));
    }
  });
  const linhas: LinhaPosicao[] = [];
  let totalClientes = 0;
  let totalFornecedores = 0;
  [...p.adiantamentos]
    .filter((a) => a.status !== 'CANCELADO' && a.data <= p.ate)
    .sort((a, b) => a.tipo.localeCompare(b.tipo) || a.data.localeCompare(b.data))
    .forEach((a) => {
      const valor = r2(Number(a.valor || 0));
      const usado = r2(comp.get(a.id) || 0);
      const saldo = r2(valor - usado);
      if (saldo <= 0) {
        return;
      }
      if (a.tipo === 'CLIENTE') {
        totalClientes = r2(totalClientes + saldo);
      } else {
        totalFornecedores = r2(totalFornecedores + saldo);
      }
      linhas.push({
        Tipo:
          a.tipo === 'CLIENTE'
            ? 'Adiantamento de cliente (a entregar/devolver)'
            : 'Adiantamento a fornecedor (a compensar/receber)',
        Parceiro: a.parceiro?.nome || '-',
        Documento: a.parceiro?.cnpj_cpf || '-',
        Data: a.data.split('-').reverse().join('/'),
        Origem: a.origem,
        Descricao: a.descricao || '',
        Valor: valor,
        Compensado_ate_a_data: usado,
        Saldo_na_data: saldo,
        Conta_contabil:
          (a.tipo === 'CLIENTE' ? p.contaClientes : p.contaFornecedores) || 'não informada',
      });
    });
  return { linhas, totalClientes, totalFornecedores };
}
