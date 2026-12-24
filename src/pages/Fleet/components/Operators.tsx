import React, { useMemo, useState } from 'react';
import toast from 'react-hot-toast';
import { Check, Edit3, Pause, Play, Plus, Search, Trash2, User, Users } from 'lucide-react';
import { ModernTable } from '../../../components/DataTable/ModernTable';
import { EmptyState } from '../../../components/Feedback/EmptyState';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { CampoMoeda } from '../../../components/Form/CampoNumero';
import { SearchableSelect } from '../../../components/Forms/SearchableSelect';
import { useConfirm } from '../../../contexts/ConfirmContext';
import { usePermissions } from '../../../hooks/usePermissions';
import { formatDateBR } from '../../../utils/date';
import { SITUACAO_CNH, useOperators, type Operador } from '../hooks/useOperators';

const CATEGORIAS = ['A', 'B', 'C', 'D', 'E', 'AB', 'AC', 'AD', 'AE'];

/** Cadastro de tratoristas e motoristas, com categoria e validade da CNH. */
export const Operators: React.FC = () => {
  const { operadores, loading, saveOperator, isSaving, toggleOperator, deleteOperator } =
    useOperators();
  const { confirm } = useConfirm();
  const { can } = usePermissions();
  const podeEscrever = can('frota', 'write');
  const podeExcluir = can('frota', 'delete');

  const [busca, setBusca] = useState('');
  const [aberto, setAberto] = useState(false);
  const [emEdicao, setEmEdicao] = useState<Operador | null>(null);
  const [chave, setChave] = useState(0);

  const linhas = useMemo(() => {
    const t = busca.trim().toLowerCase();
    return operadores.filter((o) => !t || o.nome.toLowerCase().includes(t));
  }, [operadores, busca]);
  const vencidas = operadores.filter((o) => o.ativo && o.situacao_cnh === 'VENCIDA').length;
  const aVencer = operadores.filter((o) => o.ativo && o.situacao_cnh === 'VENCE_EM_BREVE').length;

  const abrir = (o: Operador | null) => {
    setEmEdicao(o);
    setChave((n) => n + 1);
    setAberto(true);
  };

  const excluir = async (o: Operador) => {
    const ok = await confirm({
      title: 'Excluir operador',
      description: `${o.nome} sai do cadastro. O nome continua nos abastecimentos e apontamentos já lançados. Para só tirar das listas de escolha, use Inativar.`,
      confirmText: 'Excluir',
      cancelText: 'Voltar',
      variant: 'danger',
    });
    if (ok) {
      deleteOperator(o.id);
    }
  };

  return (
    <div className="operators">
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
          Tratoristas e motoristas, com categoria e validade da CNH.
          {(vencidas > 0 || aVencer > 0) && (
            <strong style={{ color: vencidas > 0 ? '#dc2626' : '#b45309', marginLeft: '6px' }}>
              {vencidas > 0 ? `${vencidas} com CNH vencida` : ''}
              {vencidas > 0 && aVencer > 0 ? ' · ' : ''}
              {aVencer > 0 ? `${aVencer} vencendo em 30 dias` : ''}
            </strong>
          )}
        </div>
        <div className="tauze-search-wrapper" style={{ minWidth: '200px' }}>
          <Search size={18} className="s-icon" />
          <input
            className="tauze-search-input"
            placeholder="Buscar operador..."
            value={busca}
            onChange={(e) => setBusca(e.target.value)}
          />
        </div>
        {podeEscrever && (
          <button type="button" className="primary-btn" onClick={() => abrir(null)}>
            <Plus size={16} /> Novo operador
          </button>
        )}
      </div>

      <ModernTable
        data={linhas}
        loading={loading}
        hideHeader={true}
        emptyState={
          <EmptyState
            title="Nenhum operador cadastrado"
            description="Cadastre tratoristas e motoristas para escolhê-los nos abastecimentos e apontamentos e acompanhar a validade da CNH."
            actionLabel={podeEscrever ? 'Novo operador' : undefined}
            onAction={podeEscrever ? () => abrir(null) : undefined}
            icon={Users}
          />
        }
        columns={[
          {
            header: 'Operador',
            accessor: (o: Operador) => (
              <div
                style={{
                  display: 'flex',
                  flexDirection: 'column',
                  textAlign: 'left',
                  opacity: o.ativo ? 1 : 0.55,
                }}
              >
                <span style={{ fontWeight: 800 }}>{o.nome}</span>
                <span className="sub-meta" style={{ fontSize: '11px' }}>
                  {o.telefone || 'Sem telefone'}
                  {!o.ativo ? ' · inativo' : ''}
                </span>
              </div>
            ),
            align: 'left' as const,
          },
          {
            header: 'CNH',
            accessor: (o: Operador) => (
              <span style={{ fontSize: '12px', fontWeight: 600 }}>
                {o.cnh_categoria ? `Categoria ${o.cnh_categoria}` : '—'}
                {o.cnh_validade ? ` · até ${formatDateBR(o.cnh_validade)}` : ''}
              </span>
            ),
            align: 'center' as const,
          },
          {
            header: 'Situação',
            accessor: (o: Operador) => {
              const s = SITUACAO_CNH[o.situacao_cnh];
              return (
                <span
                  style={{
                    fontSize: '11px',
                    fontWeight: 700,
                    color: s.cor,
                    background: s.fundo,
                    padding: '4px 10px',
                    borderRadius: '20px',
                    whiteSpace: 'nowrap',
                  }}
                >
                  {s.rotulo}
                </span>
              );
            },
            align: 'center' as const,
          },
        ]}
        actions={(o: Operador) => (
          <div className="modern-actions">
            {podeEscrever && (
              <button className="action-dot edit" title="Editar" onClick={() => abrir(o)}>
                <Edit3 size={18} />
              </button>
            )}
            {podeEscrever && (
              <button
                className="action-dot"
                title={o.ativo ? 'Inativar' : 'Reativar'}
                onClick={() => toggleOperator({ id: o.id, ativo: !o.ativo })}
              >
                {o.ativo ? <Pause size={18} /> : <Play size={18} />}
              </button>
            )}
            {podeExcluir && (
              <button className="action-dot delete" title="Excluir" onClick={() => excluir(o)}>
                <Trash2 size={18} />
              </button>
            )}
          </div>
        )}
      />

      <OperatorForm
        key={`op-${chave}`}
        isOpen={aberto}
        item={emEdicao}
        isSaving={isSaving}
        onClose={() => setAberto(false)}
        onSubmit={(d) => saveOperator(d, { onSuccess: () => setAberto(false) })}
      />
    </div>
  );
};

const OperatorForm: React.FC<{
  isOpen: boolean;
  item: Operador | null;
  isSaving: boolean;
  onClose: () => void;
  onSubmit: (d: import('../hooks/useOperators').DadosOperador) => void;
}> = ({ isOpen, item, isSaving, onClose, onSubmit }) => {
  const { can } = usePermissions();
  const veCusto = can('financeiro', 'read');
  const [nome, setNome] = useState(item?.nome || '');
  const [categoria, setCategoria] = useState(item?.cnh_categoria || '');
  const [validade, setValidade] = useState(item?.cnh_validade || '');
  const [telefone, setTelefone] = useState(item?.telefone || '');
  const [custoHora, setCustoHora] = useState(
    item?.custo_hora !== null && item?.custo_hora !== undefined ? String(item.custo_hora) : ''
  );
  const [observacao, setObservacao] = useState(item?.observacao || '');

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    if (!nome.trim()) {
      toast.error('Informe o nome do operador.');
      return;
    }
    if (validade && validade < '1990-01-01') {
      toast.error('A validade da CNH não parece correta.');
      return;
    }
    if (validade && !categoria) {
      toast.error('Informe a categoria da CNH junto com a validade.');
      return;
    }
    onSubmit({
      id: item?.id,
      nome,
      cnh_categoria: categoria || null,
      cnh_validade: validade || null,
      telefone: telefone || null,
      observacao: observacao || null,
      custo_hora: veCusto ? (custoHora === '' ? null : Number(custoHora)) : undefined,
    });
  };

  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={handleSubmit}
      title={item ? 'Editar operador' : 'Novo operador'}
      subtitle="Tratorista ou motorista da fazenda."
      icon={User}
      loading={isSaving}
      submitLabel={item ? 'Salvar alterações' : 'Cadastrar'}
      iconSubmit={Check}
    >
      <section className="tauze-form-section" style={{ marginBottom: 0 }}>
        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
            <label className="tauze-label">Nome</label>
            <input
              className="tauze-input"
              value={nome}
              onChange={(e) => setNome(e.target.value)}
              placeholder="Nome completo"
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Categoria da CNH</label>
            <SearchableSelect
              value={categoria}
              onChange={(v: any) => setCategoria(v)}
              options={[
                { value: '', label: 'Sem CNH' },
                ...CATEGORIAS.map((c) => ({ value: c, label: c })),
              ]}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Validade da CNH</label>
            <input
              className="tauze-input"
              type="date"
              value={validade}
              onChange={(e) => setValidade(e.target.value)}
            />
          </div>
          <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
            <label className="tauze-label">Telefone</label>
            <input
              className="tauze-input"
              value={telefone}
              onChange={(e) => setTelefone(e.target.value)}
              placeholder="(00) 00000-0000"
            />
          </div>
          {veCusto && (
            <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
              <label className="tauze-label">
                Custo por hora (R$) — salário e encargos ÷ horas do mês
              </label>
              <CampoMoeda
                min="0"
                value={custoHora}
                onChange={(e) => setCustoHora(e.target.value)}
                placeholder="Opcional: soma ao custo do serviço"
              />
              <span style={{ fontSize: '12px', color: 'hsl(var(--text-muted))' }}>
                Entra no custo dos animais junto com a máquina. Se a categoria de mão de obra ou
                folha já está marcada para rateio no custeio, o operador não é somado, para não
                contar duas vezes.
              </span>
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
