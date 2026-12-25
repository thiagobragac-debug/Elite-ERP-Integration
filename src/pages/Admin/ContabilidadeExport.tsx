import { concordar } from '../../lib/concordar';
import React, { useState } from 'react';
import toast from 'react-hot-toast';
import { useTenant } from '../../contexts/TenantContext';
import { gerarCsvContabil, lancamentosDoPeriodo, type Regime } from '../../utils/contabilidade';
import { hojeBrasilia } from '../../utils/date';
import { mensagemAmigavel } from '../../utils/erros';
import { carregarLancamentos } from './contabilidadeFontes';
import { Breadcrumb } from '../../components/Navigation/Breadcrumb';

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
      const todos = await carregarLancamentos(activeTenantId, regime, de, ate);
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
      toast.success(concordar(`${itens.length} lançamento(s) exportado(s).`));
    } catch (err) {
      // arquivo pela metade é pior que nenhum: qualquer leitura que falhe cancela a geração
      toast.error(`O arquivo não foi gerado: ${mensagemAmigavel(err)}`);
    } finally {
      setGerando(false);
    }
  };

  return (
    <div className="animate-slide-up">
      <header className="page-header">
        <Breadcrumb
          paths={[
            { label: 'Administração', href: '/admin/intelligence' },
            { label: 'Contabilidade' },
          ]}
        />
        <h1 className="page-title">Contabilidade</h1>
        <p className="page-subtitle">
          Competência usa a data de emissão e o valor do título. Caixa traz cada pagamento ou
          recebimento na data em que o dinheiro se moveu, inclusive os parciais e os adiantamentos.
          Títulos cancelados não entram.
        </p>
      </header>
      <div
        style={{ display: 'grid', gap: 16, maxWidth: 640, gridTemplateColumns: 'minmax(0, 1fr)' }}
      >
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
          className="glass-btn secondary"
          disabled={gerando || !de || !ate || de > ate}
          onClick={() => void gerar()}
        >
          {gerando ? 'Gerando…' : 'Baixar CSV'}
        </button>
      </div>
    </div>
  );
};

export default ContabilidadeExport;
