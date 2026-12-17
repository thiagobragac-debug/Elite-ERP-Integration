import React, { useState } from 'react';
import toast from 'react-hot-toast';
import { FileSpreadsheet } from 'lucide-react';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import {
  gerarCsvContabil,
  lancamentosDoPeriodo,
  paraLancamento,
  type Regime,
} from '../../utils/contabilidade';
import { hojeBrasilia } from '../../utils/date';

// UX-11: "Lançamentos para a contabilidade": contas a pagar e a receber do período, por competência
// (data de emissão) ou por caixa (data da baixa), em CSV com separador ";" e vírgula decimal.

const hoje = () => hojeBrasilia();
const inicioDoMes = () => `${hoje().slice(0, 8)}01`;

export const ContabilidadeExport: React.FC = () => {
  const { activeTenantId } = useTenant();
  const [regime, setRegime] = useState<Regime>('competencia');
  const [de, setDe] = useState(inicioDoMes());
  const [ate, setAte] = useState(hoje());
  const [gerando, setGerando] = useState(false);

  const gerar = async () => {
    if (!activeTenantId) {
      return;
    }
    setGerando(true);
    try {
      const colunasP =
        'descricao, documento, data_emissao, data_vencimento, data_pagamento, valor_total, valor_pago, status';
      const colunasR =
        'descricao, documento, data_emissao, data_vencimento, data_recebimento, valor_total, valor_pago, status';
      const [p, r] = await Promise.all([
        supabase.from('contas_pagar').select(colunasP).eq('tenant_id', activeTenantId).limit(20000),
        supabase
          .from('contas_receber')
          .select(colunasR)
          .eq('tenant_id', activeTenantId)
          .limit(20000),
      ]);
      if (p.error || r.error) {
        throw p.error ?? r.error;
      }
      const todos = [
        ...(p.data ?? []).map((c: any) => paraLancamento('Pagar', c)),
        ...(r.data ?? []).map((c: any) => paraLancamento('Receber', c)),
      ];
      const itens = lancamentosDoPeriodo(todos, regime, de, ate);
      if (itens.length === 0) {
        toast.error('Nenhum lançamento no período.');
        return;
      }
      const blob = new Blob([gerarCsvContabil(itens, regime)], { type: 'text/csv;charset=utf-8;' });
      const a = document.createElement('a');
      a.href = URL.createObjectURL(blob);
      a.download = `lancamentos-contabilidade-${regime}-${de}-a-${ate}.csv`;
      a.click();
      URL.revokeObjectURL(a.href);
      toast.success(`${itens.length} lançamento(s) exportado(s).`);
    } catch {
      toast.error('Não foi possível gerar o arquivo agora.');
    } finally {
      setGerando(false);
    }
  };

  return (
    <div style={{ display: 'grid', gap: 16, padding: 24, maxWidth: 640 }}>
      <h2 style={{ margin: 0, display: 'flex', gap: 8, alignItems: 'center' }}>
        <FileSpreadsheet size={20} /> Lançamentos para a contabilidade
      </h2>
      <p style={{ margin: 0, color: 'hsl(var(--text-muted))' }}>
        Competência usa a data de emissão; caixa usa a data em que o título foi pago ou recebido.
      </p>
      <label>
        Regime
        <select
          className="tauze-input"
          value={regime}
          onChange={(e) => setRegime(e.target.value as Regime)}
        >
          <option value="competencia">Competência</option>
          <option value="caixa">Caixa</option>
        </select>
      </label>
      <div style={{ display: 'flex', gap: 12, flexWrap: 'wrap' }}>
        <label>
          De
          <input
            type="date"
            className="tauze-input"
            value={de}
            onChange={(e) => setDe(e.target.value)}
          />
        </label>
        <label>
          Até
          <input
            type="date"
            className="tauze-input"
            value={ate}
            onChange={(e) => setAte(e.target.value)}
          />
        </label>
      </div>
      <button
        type="button"
        className="tauze-btn"
        disabled={gerando || !de || !ate || de > ate}
        onClick={() => void gerar()}
      >
        {gerando ? 'Gerando…' : 'Baixar CSV'}
      </button>
    </div>
  );
};

export default ContabilidadeExport;
