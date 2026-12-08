import React, { useMemo, useState } from 'react';
import toast from 'react-hot-toast';
import { Check, Fuel, Plus, Search, Trash2 } from 'lucide-react';
import { ModernTable } from '../../../components/DataTable/ModernTable';
import { EmptyState } from '../../../components/Feedback/EmptyState';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { SearchableSelect } from '../../../components/Forms/SearchableSelect';
import { useConfirm } from '../../../contexts/ConfirmContext';
import { usePermissions } from '../../../hooks/usePermissions';
import { formatDateBR } from '../../../utils/date';
import {
  SITUACAO_BOMBA,
  useBombaFechamentos,
  type DadosFechamentoBomba,
  type FechamentoBomba,
} from '../hooks/useFleetControls';

const litros = (n: number) =>
  `${Number(n).toLocaleString('pt-BR', { maximumFractionDigits: 1 })} L`;

const somaDia = (iso: string, dias: number) => {
  const d = new Date(`${iso}T12:00:00`);
  d.setDate(d.getDate() + dias);
  return d.toISOString().slice(0, 10);
};

/** Fechamento da bomba interna: o que o medidor da bomba mediu contra o que o estoque baixou. */
export const PumpClosing: React.FC = () => {
  const { fechamentos, tanques, loading, saveFechamento, isSaving, deleteFechamento } =
    useBombaFechamentos();
  const { confirm } = useConfirm();
  const { can } = usePermissions();
  const podeEscrever = can('frota', 'write');
  const podeExcluir = can('frota', 'delete');

  const [busca, setBusca] = useState('');
  const [aberto, setAberto] = useState(false);
  const [chave, setChave] = useState(0);

  const linhas = useMemo(() => {
    const t = busca.trim().toLowerCase();
    return fechamentos.filter((f) => !t || f.deposito_nome.toLowerCase().includes(t));
  }, [fechamentos, busca]);
  const divergentes = fechamentos.filter((f) => f.situacao !== 'OK').length;

  const abrir = () => {
    setChave((n) => n + 1);
    setAberto(true);
  };

  const excluir = async (f: FechamentoBomba) => {
    const ok = await confirm({
      title: 'Excluir fechamento',
      description: `O fechamento de ${f.deposito_nome} (${formatDateBR(f.data_inicio)} a ${formatDateBR(f.data_fim)}) sai do histórico. As leituras e o estoque não mudam.`,
      confirmText: 'Excluir',
      cancelText: 'Voltar',
      variant: 'danger',
    });
    if (ok) {
      deleteFechamento(f.id);
    }
  };

  return (
    <div className="fleet-pump">
      <div
        style={{
          display: 'flex',
          flexWrap: 'wrap',
          alignItems: 'center',
          gap: '12px',
          marginBottom: '16px',
        }}
      >
        <div
          style={{ flex: 1, minWidth: '240px', fontSize: '13px', color: 'hsl(var(--text-muted))' }}
        >
          Compara o medidor da bomba com o diesel baixado do estoque nos abastecimentos do período.
          {divergentes > 0 && (
            <strong style={{ color: '#dc2626', marginLeft: '6px' }}>
              {divergentes} fechamento(s) com diferença
            </strong>
          )}
        </div>
        <div className="tauze-search-wrapper" style={{ minWidth: '200px' }}>
          <Search size={18} className="s-icon" />
          <input
            className="tauze-search-input"
            placeholder="Buscar tanque..."
            value={busca}
            onChange={(e) => setBusca(e.target.value)}
          />
        </div>
        {podeEscrever && (
          <button type="button" className="primary-btn" onClick={abrir}>
            <Plus size={16} /> Novo fechamento
          </button>
        )}
      </div>

      <ModernTable
        data={linhas}
        loading={loading}
        hideHeader={true}
        emptyState={
          <EmptyState
            title="Nenhum fechamento da bomba"
            description="Anote a leitura do medidor da bomba no início e no fim do período para conferir se todo o diesel que saiu foi lançado."
            actionLabel={podeEscrever ? 'Novo fechamento' : undefined}
            onAction={podeEscrever ? abrir : undefined}
            icon={Fuel}
          />
        }
        columns={[
          {
            header: 'Tanque / período',
            accessor: (f: FechamentoBomba) => (
              <div style={{ display: 'flex', flexDirection: 'column', textAlign: 'left' }}>
                <span style={{ fontWeight: 800 }}>{f.deposito_nome}</span>
                <span className="sub-meta" style={{ fontSize: '11px' }}>
                  {formatDateBR(f.data_inicio)} a {formatDateBR(f.data_fim)}
                </span>
              </div>
            ),
            align: 'left' as const,
          },
          {
            header: 'Bomba',
            accessor: (f: FechamentoBomba) => (
              <div style={{ display: 'flex', flexDirection: 'column', textAlign: 'center' }}>
                <span style={{ fontWeight: 700 }}>{litros(f.litros_bomba)}</span>
                <span className="sub-meta" style={{ fontSize: '11px' }}>
                  {Number(f.leitura_inicial).toLocaleString('pt-BR')} →{' '}
                  {Number(f.leitura_final).toLocaleString('pt-BR')}
                </span>
              </div>
            ),
            align: 'center' as const,
          },
          {
            header: 'Estoque',
            accessor: (f: FechamentoBomba) => (
              <span style={{ fontWeight: 700 }}>{litros(f.litros_estoque)}</span>
            ),
            align: 'center' as const,
          },
          {
            header: 'Diferença',
            accessor: (f: FechamentoBomba) => {
              const s = SITUACAO_BOMBA[f.situacao];
              return (
                <div
                  style={{ display: 'flex', flexDirection: 'column', textAlign: 'center' }}
                  title={s.ajuda}
                >
                  <span style={{ fontWeight: 700 }}>
                    {f.diferenca > 0 ? '+' : ''}
                    {litros(f.diferenca)}
                    {f.diferenca_pct !== null
                      ? ` (${Number(f.diferenca_pct).toLocaleString('pt-BR')}%)`
                      : ''}
                  </span>
                  <span
                    style={{
                      alignSelf: 'center',
                      fontSize: '11px',
                      fontWeight: 700,
                      color: s.cor,
                      background: s.fundo,
                      padding: '3px 10px',
                      borderRadius: '20px',
                      whiteSpace: 'nowrap',
                      marginTop: '2px',
                    }}
                  >
                    {s.rotulo}
                  </span>
                </div>
              );
            },
            align: 'center' as const,
          },
        ]}
        actions={(f: FechamentoBomba) => (
          <div className="modern-actions">
            {podeExcluir && (
              <button className="action-dot delete" title="Excluir" onClick={() => excluir(f)}>
                <Trash2 size={18} />
              </button>
            )}
          </div>
        )}
      />

      <PumpForm
        key={`bomba-${chave}`}
        isOpen={aberto}
        isSaving={isSaving}
        tanques={tanques}
        fechamentos={fechamentos}
        onClose={() => setAberto(false)}
        onSubmit={(d) => saveFechamento(d, { onSuccess: () => setAberto(false) })}
      />
    </div>
  );
};

const PumpForm: React.FC<{
  isOpen: boolean;
  isSaving: boolean;
  tanques: { id: string; nome: string }[];
  fechamentos: FechamentoBomba[];
  onClose: () => void;
  onSubmit: (d: DadosFechamentoBomba) => void;
}> = ({ isOpen, isSaving, tanques, fechamentos, onClose, onSubmit }) => {
  const hoje = new Date().toISOString().slice(0, 10);
  const [tanque, setTanque] = useState('');
  const [inicio, setInicio] = useState('');
  const [fim, setFim] = useState(hoje);
  const [leituraIni, setLeituraIni] = useState('');
  const [leituraFim, setLeituraFim] = useState('');
  const [observacao, setObservacao] = useState('');

  // Sugere começar de onde o último fechamento do tanque parou.
  const escolherTanque = (id: string) => {
    setTanque(id);
    const ultimo = fechamentos
      .filter((f) => f.deposito_id === id)
      .sort((a, b) => b.data_fim.localeCompare(a.data_fim))[0];
    if (ultimo) {
      setInicio(somaDia(ultimo.data_fim, 1));
      setLeituraIni(String(ultimo.leitura_final));
    } else {
      setInicio('');
      setLeituraIni('');
    }
  };

  const bomba =
    leituraIni !== '' && leituraFim !== '' ? Number(leituraFim) - Number(leituraIni) : null;

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    if (!tanque) {
      toast.error('Escolha o tanque.');
      return;
    }
    if (!inicio || !fim) {
      toast.error('Informe o período do fechamento.');
      return;
    }
    if (fim < inicio) {
      toast.error('A data final não pode ser anterior à inicial.');
      return;
    }
    if (fim > hoje) {
      toast.error('O período não pode terminar no futuro.');
      return;
    }
    if (leituraIni === '' || leituraFim === '') {
      toast.error('Informe a leitura do medidor da bomba no início e no fim.');
      return;
    }
    if (Number(leituraFim) < Number(leituraIni)) {
      toast.error('A leitura final não pode ser menor que a inicial.');
      return;
    }
    onSubmit({
      deposito_id: tanque,
      data_inicio: inicio,
      data_fim: fim,
      leitura_inicial: Number(leituraIni),
      leitura_final: Number(leituraFim),
      observacao: observacao.trim() || null,
    });
  };

  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={handleSubmit}
      title="Novo fechamento da bomba"
      subtitle="Leitura do medidor da bomba no início e no fim do período."
      icon={Fuel}
      loading={isSaving}
      submitLabel="Registrar fechamento"
      iconSubmit={Check}
    >
      <section className="tauze-form-section" style={{ marginBottom: 0 }}>
        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
            <label className="tauze-label">Tanque</label>
            <SearchableSelect
              value={tanque}
              onChange={(v: any) => escolherTanque(v)}
              options={tanques.map((t) => ({ value: t.id, label: t.nome }))}
              placeholder="Selecione o tanque..."
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">De</label>
            <input
              className="tauze-input"
              type="date"
              value={inicio}
              max={hoje}
              onChange={(e) => setInicio(e.target.value)}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Até</label>
            <input
              className="tauze-input"
              type="date"
              value={fim}
              max={hoje}
              onChange={(e) => setFim(e.target.value)}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Leitura inicial da bomba</label>
            <input
              className="tauze-input"
              type="number"
              min="0"
              step="0.1"
              value={leituraIni}
              onChange={(e) => setLeituraIni(e.target.value)}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Leitura final da bomba</label>
            <input
              className="tauze-input"
              type="number"
              min="0"
              step="0.1"
              value={leituraFim}
              onChange={(e) => setLeituraFim(e.target.value)}
            />
          </div>
          {bomba !== null && (
            <div
              className="tauze-field-group"
              style={{ gridColumn: '1 / -1', fontSize: '13px', fontWeight: 700 }}
            >
              {bomba >= 0
                ? `A bomba bombeou ${litros(bomba)} no período.`
                : 'A leitura final está menor que a inicial.'}
            </div>
          )}
          <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
            <label className="tauze-label">Observações</label>
            <textarea
              className="tauze-input tauze-textarea"
              rows={2}
              value={observacao}
              onChange={(e) => setObservacao(e.target.value)}
            />
          </div>
        </div>
      </section>
    </SidePanel>
  );
};
