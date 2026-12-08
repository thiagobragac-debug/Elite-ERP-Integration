import React, { useEffect, useState } from 'react';
import { Building2, Calendar, CreditCard, Receipt } from 'lucide-react';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { SearchableSelect } from './SearchableSelect';
import { getTodayStr } from '../../utils/date';

/**
 * Campos da conta a pagar gerada por um documento da Frota (ordem de serviço, abastecimento em
 * posto). O título nasce do documento: aqui só se escolhe a quem se deve, quando vence e como
 * será pago. O valor vem do próprio documento e é conferido pelo servidor.
 */

export const FORMAS_PAGAMENTO = [
  'Boleto',
  'PIX',
  'Transferência',
  'Cartão',
  'Dinheiro',
  'Faturado',
];

export interface DadosContaPagar {
  fornecedorId: string;
  vencimento: string;
  metodo: string;
}

/** YYYY-MM-DD local somado de n dias (padrão de vencimento: 30 dias). */
export function somaDias(dataISO: string, dias: number): string {
  const [a, m, d] = dataISO.split('-').map(Number);
  const dt = new Date(a, (m || 1) - 1, (d || 1) + dias);
  const p = (n: number) => String(n).padStart(2, '0');
  return `${dt.getFullYear()}-${p(dt.getMonth() + 1)}-${p(dt.getDate())}`;
}

export const contaPagarInicial = (fornecedorId?: string | null): DadosContaPagar => ({
  fornecedorId: fornecedorId || '',
  vencimento: somaDias(getTodayStr(), 30),
  metodo: 'Boleto',
});

/** Mensagem do que falta, ou null se está completo. */
export function faltaNaContaPagar(
  d: DadosContaPagar,
  rotuloFornecedor = 'o fornecedor'
): string | null {
  if (!d.fornecedorId) {
    return `Informe ${rotuloFornecedor} da conta a pagar.`;
  }
  if (!d.vencimento) {
    return 'Informe a data de vencimento da conta a pagar.';
  }
  return null;
}

interface ContaPagarCamposProps {
  valor: DadosContaPagar;
  onChange: (v: DadosContaPagar) => void;
  /** rótulo do campo de fornecedor: "Oficina / fornecedor", "Posto"... */
  rotuloFornecedor?: string;
  /** esconde o seletor de fornecedor quando o documento já tem o seu (ex.: posto do abastecimento) */
  semFornecedor?: boolean;
}

export const ContaPagarCampos: React.FC<ContaPagarCamposProps> = ({
  valor,
  onChange,
  rotuloFornecedor = 'Fornecedor',
  semFornecedor = false,
}) => {
  const { activeTenantId } = useTenant();
  const [fornecedores, setFornecedores] = useState<{ value: string; label: string }[]>([]);

  useEffect(() => {
    if (semFornecedor || !activeTenantId) {
      return;
    }
    let ativo = true;
    (async () => {
      // só fornecedor ativo: bloqueado ou inativo não recebe título novo (o servidor também recusa)
      const { data } = await supabase
        .from('parceiros')
        .select('id, nome, fantasia, status')
        .eq('tenant_id', activeTenantId)
        .eq('is_supplier', true)
        .eq('status', 'ATIVO')
        .order('nome');
      if (ativo) {
        setFornecedores(
          (data || []).map((f: any) => ({ value: f.id, label: f.fantasia || f.nome || 'Sem nome' }))
        );
      }
    })();
    return () => {
      ativo = false;
    };
  }, [activeTenantId, semFornecedor]);

  return (
    <div className="tauze-input-grid grid-col-2">
      {!semFornecedor && (
        <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
          <label className="tauze-label">
            <Building2 size={14} /> {rotuloFornecedor}
          </label>
          <SearchableSelect
            value={valor.fornecedorId}
            onChange={(v: any) => onChange({ ...valor, fornecedorId: v })}
            options={fornecedores}
            placeholder={
              fornecedores.length === 0
                ? 'Nenhum fornecedor ativo cadastrado'
                : 'Selecione a quem se deve...'
            }
          />
          {fornecedores.length === 0 && (
            <div
              className="tauze-field-hint"
              style={{ fontSize: '11px', color: 'hsl(var(--text-muted))', marginTop: '6px' }}
            >
              Cadastre o fornecedor em Compra &amp; Cotação &gt; Fornecedores.
            </div>
          )}
        </div>
      )}
      <div className="tauze-field-group">
        <label className="tauze-label">
          <Calendar size={14} /> Vencimento
        </label>
        <input
          type="date"
          className="tauze-input"
          value={valor.vencimento}
          onChange={(e) => onChange({ ...valor, vencimento: e.target.value })}
        />
      </div>
      <div className="tauze-field-group">
        <label className="tauze-label">
          <CreditCard size={14} /> Forma de pagamento
        </label>
        <SearchableSelect
          value={valor.metodo}
          onChange={(v: any) => onChange({ ...valor, metodo: v })}
          options={FORMAS_PAGAMENTO.map((f) => ({ value: f, label: f }))}
        />
      </div>
    </div>
  );
};

/** Resumo de um título já gerado pelo documento (vem do embed contas_pagar do documento). */
export const ResumoTitulo: React.FC<{
  titulo?: { status?: string; valor_total?: number; data_vencimento?: string } | null;
}> = ({ titulo }) => {
  if (!titulo) {
    return null;
  }
  const pago = String(titulo.status || '').toUpperCase() === 'PAGO';
  const [a, m, d] = String(titulo.data_vencimento || '')
    .slice(0, 10)
    .split('-');
  return (
    <span
      style={{
        display: 'inline-flex',
        alignItems: 'center',
        gap: '4px',
        fontSize: '10px',
        fontWeight: 700,
        padding: '2px 8px',
        borderRadius: '12px',
        color: pago ? '#059669' : '#b45309',
        background: pago ? 'rgba(16, 185, 129, 0.12)' : 'rgba(245, 158, 11, 0.14)',
        whiteSpace: 'nowrap',
      }}
      title={pago ? 'Conta a pagar quitada no Financeiro' : 'Conta a pagar em aberto no Financeiro'}
    >
      <Receipt size={11} />
      {pago ? 'Pago' : `A pagar${d ? ` · vence ${d}/${m}/${a}` : ''}`}
    </span>
  );
};
