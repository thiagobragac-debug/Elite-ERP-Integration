import { concordar } from '../../../lib/concordar';
import React, { useEffect, useState } from 'react';
import { FileSpreadsheet } from 'lucide-react';
import toast from 'react-hot-toast';
import { supabase } from '../../../lib/supabase';
import { useTenant } from '../../../contexts/TenantContext';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { SearchableSelect } from '../../../components/Forms/SearchableSelect';
import { DateInput } from '../../../components/Form/DateInput';
import { exportToExcel } from '../../../utils/export';
import { formatDateBR, getTodayStr } from '../../../utils/date';
import { traduzirErroFinanceiro } from '../titulos';
import { lerTudo } from '../../../utils/supabasePaging';

/** Livro caixa do período (cada entrada e saída das contas, com categoria, documento e lote) para o contador. */
export const LivroCaixaPanel: React.FC<{ isOpen: boolean; onClose: () => void }> = ({
  isOpen,
  onClose,
}) => {
  const { activeTenantId } = useTenant();
  const hoje = getTodayStr();
  const [ini, setIni] = useState(`${hoje.slice(0, 7)}-01`);
  const [fim, setFim] = useState(hoje);
  const [conta, setConta] = useState('');
  const [contas, setContas] = useState<{ id: string; banco: string; descricao: string | null }[]>(
    []
  );
  const [loading, setLoading] = useState(false);

  useEffect(() => {
    if (!isOpen || !activeTenantId) {
      return;
    }
    supabase
      .from('contas_bancarias')
      .select('id, banco, descricao')
      .eq('tenant_id', activeTenantId)
      .order('banco')
      .then(({ data }) => setContas((data as any[]) || []));
  }, [isOpen, activeTenantId]);

  const exportar = async (e?: React.FormEvent) => {
    e?.preventDefault?.();
    if (!ini || !fim || fim < ini) {
      return toast.error('Informe um período válido.');
    }
    setLoading(true);
    try {
      const { data, error } = await lerTudo<any>(
        supabase.rpc('financeiro_livro_caixa', {
          p_inicio: ini,
          p_fim: fim,
          p_conta: conta || null,
        }),
        { completo: true }
      );
      if (error) {
        throw error;
      }
      const rows = (data as any[]) || [];
      if (rows.length === 0) {
        return toast.error('Nenhuma movimentação no período.');
      }
      const ORIGEM: Record<string, string> = {
        PAGAR: 'Pagamento',
        RECEBER: 'Recebimento',
        ESTORNO: 'Estorno',
        AJUSTE: 'Ajuste de saldo',
        SALDO_INICIAL: 'Saldo inicial',
        TRANSFERENCIA: 'Transferência entre contas',
      };
      exportToExcel(
        rows.map((r) => ({
          Data: formatDateBR(r.data),
          Conta: r.conta,
          Tipo: r.tipo === 'CREDITO' ? 'Entrada' : 'Saída',
          Valor: Number(r.valor),
          Historico: r.descricao,
          Origem: ORIGEM[r.origem] || r.origem,
          Categoria: r.categoria,
          Natureza_LCDPR: r.natureza_lcdpr,
          Fornecedor_Cliente: r.parceiro,
          Documento: r.documento,
          Centro_de_Custo: r.centro_custo,
          Lote: r.lote,
        })),
        `livro_caixa_${ini}_a_${fim}`
      );
      toast.success(concordar(`${rows.length} movimentação(ões) exportada(s).`));
      onClose();
    } catch (err) {
      toast.error(traduzirErroFinanceiro(err));
    } finally {
      setLoading(false);
    }
  };

  return (
    <SidePanel
      size="medium"
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={exportar}
      title="Exportar para o contador"
      subtitle="Livro caixa: todas as entradas e saídas das contas no período"
      icon={FileSpreadsheet}
      loading={loading}
      submitLabel="Exportar Excel"
    >
      <section className="tauze-form-section">
        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group">
            <label className="tauze-label">De *</label>
            <DateInput
              className="tauze-input"
              type="date"
              value={ini}
              onChange={(e) => setIni(e.target.value)}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Até *</label>
            <DateInput
              className="tauze-input"
              type="date"
              value={fim}
              onChange={(e) => setFim(e.target.value)}
            />
          </div>
        </div>
        <div className="tauze-field-group" style={{ marginTop: 14 }}>
          <label className="tauze-label">Conta</label>
          <SearchableSelect
            value={conta}
            onChange={(v: string) => setConta(v)}
            options={[
              { value: '', label: 'Todas as contas' },
              ...contas.map((c) => ({ value: c.id, label: c.descricao || c.banco })),
            ]}
          />
        </div>
        <p style={{ margin: '14px 0 0', fontSize: 11, color: 'hsl(var(--text-muted))' }}>
          Máximo de 800 dias por exportação. Cada linha traz categoria, natureza do LCDPR,
          documento, centro de custo e lote.
        </p>
      </section>
    </SidePanel>
  );
};
