import { concordar, quantos } from '../../../lib/concordar';
import React, { useMemo, useState } from 'react';
import { CampoNumero } from '../../../components/Form/CampoNumero';
import toast from 'react-hot-toast';
import { Check, Edit3, Fuel, Plus, Search, Trash2, Wrench } from 'lucide-react';
import { ModernTable } from '../../../components/DataTable/ModernTable';
import { EmptyState } from '../../../components/Feedback/EmptyState';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { SearchableSelect } from '../../../components/Forms/SearchableSelect';
import { useConfirm } from '../../../contexts/ConfirmContext';
import { usePermissions } from '../../../hooks/usePermissions';
import { formatDateBR, hojeBrasilia } from '../../../utils/date';
import {
  SITUACAO_BOMBA,
  composicaoSaida,
  useBombaFechamentos,
  useProdutosDoTanque,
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
  const {
    fechamentos,
    tanques,
    loading,
    saveFechamento,
    isSaving,
    deleteFechamento,
    ajustarEstoque,
    isAjustando,
  } = useBombaFechamentos();
  const { confirm } = useConfirm();
  const { can } = usePermissions();
  const podeEscrever = can('frota', 'write');
  const podeExcluir = can('frota', 'delete');

  const [busca, setBusca] = useState('');
  const [aberto, setAberto] = useState(false);
  const [chave, setChave] = useState(0);
  const [emEdicao, setEmEdicao] = useState<FechamentoBomba | null>(null);

  // Aviso de tanque sem fechamento há dias (o desvio acontece no intervalo que ninguém fecha).
  const avisosSemFechamento = useMemo(() => {
    const hoje = hojeBrasilia();
    const ultimoPorTanque = new Map<string, FechamentoBomba>();
    fechamentos.forEach((f) => {
      const u = ultimoPorTanque.get(f.deposito_id);
      if (!u || f.data_fim > u.data_fim) {
        ultimoPorTanque.set(f.deposito_id, f);
      }
    });
    return Array.from(ultimoPorTanque.values())
      .map((f) => ({
        nome: f.deposito_nome,
        dias: Math.floor(
          (new Date(`${hoje}T12:00:00`).getTime() - new Date(`${f.data_fim}T12:00:00`).getTime()) /
            86400000
        ),
      }))
      .filter((a) => a.dias >= 7);
  }, [fechamentos]);

  // Só o último fechamento de cada tanque pode ser editado (os seguintes partem da leitura final dele).
  const ehUltimoDoTanque = (f: FechamentoBomba) =>
    !fechamentos.some((o) => o.deposito_id === f.deposito_id && o.data_inicio > f.data_fim);

  const linhas = useMemo(() => {
    const t = busca.trim().toLowerCase();
    return fechamentos.filter((f) => !t || f.deposito_nome.toLowerCase().includes(t));
  }, [fechamentos, busca]);
  const divergentes = fechamentos.filter((f) => f.situacao !== 'OK').length;

  const abrir = (f: FechamentoBomba | null = null) => {
    setEmEdicao(f);
    setChave((n) => n + 1);
    setAberto(true);
  };

  const ajustar = async (f: FechamentoBomba) => {
    const dif = Number(f.saldo_fisico ?? 0) - Number(f.saldo_sistema ?? 0);
    const ok = await confirm({
      title: 'Ajustar o estoque do tanque',
      description: `A régua mediu ${Math.abs(dif).toLocaleString('pt-BR', { maximumFractionDigits: 1 })} litros a ${dif < 0 ? 'menos' : 'mais'} que o sistema em ${f.deposito_nome}. O ajuste ${dif < 0 ? 'dá saída' : 'dá entrada'} dessa diferença no estoque.`,
      confirmText: 'Gerar ajuste',
      cancelText: 'Voltar',
      variant: 'warning',
    });
    if (ok) {
      ajustarEstoque(f.id);
    }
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
              {concordar(`${divergentes} fechamento(s) com diferença`)}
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
          <button type="button" className="primary-btn" onClick={() => abrir()}>
            <Plus size={16} /> Novo fechamento
          </button>
        )}
      </div>

      {avisosSemFechamento.length > 0 && (
        <div
          role="status"
          style={{
            marginBottom: '12px',
            padding: '10px 14px',
            borderRadius: '12px',
            background: 'rgba(245, 158, 11, 0.12)',
            color: '#b45309',
            fontSize: '13px',
            fontWeight: 600,
          }}
        >
          {avisosSemFechamento.map((a) => (
            <div key={a.nome}>
              Há {quantos(a.dias, 'dia', 'dias')} sem fechamento no tanque {a.nome}. O desvio de
              combustível acontece no intervalo que ninguém fecha.
            </div>
          ))}
        </div>
      )}

      <ModernTable
        data={linhas}
        loading={loading}
        hideHeader={true}
        emptyState={
          <EmptyState
            title="Nenhum fechamento da bomba"
            description="Anote a leitura do medidor da bomba no início e no fim do período para conferir se todo o diesel que saiu foi lançado."
            actionLabel={podeEscrever ? 'Novo fechamento' : undefined}
            onAction={podeEscrever ? () => abrir() : undefined}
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
              <div style={{ display: 'flex', flexDirection: 'column', textAlign: 'center' }}>
                <span style={{ fontWeight: 700 }}>{litros(f.litros_estoque)}</span>
                {composicaoSaida(f).map((p) => (
                  <span key={p} className="sub-meta" style={{ fontSize: '11px' }}>
                    {p}
                  </span>
                ))}
              </div>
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
          {
            header: 'Saldo do tanque',
            accessor: (f: FechamentoBomba) => {
              if (f.saldo_fisico === null || f.diferenca_fisica === null) {
                return (
                  <span className="sub-meta" style={{ fontSize: '11px' }}>
                    saldo não medido
                  </span>
                );
              }
              const falta = f.situacao_fisica === 'FALTA';
              const ok = f.situacao_fisica === 'OK';
              return (
                <div style={{ display: 'flex', flexDirection: 'column', textAlign: 'center' }}>
                  <span style={{ fontWeight: 700 }}>
                    {litros(Number(f.saldo_fisico))} medido · {litros(Number(f.saldo_sistema))} no
                    sistema
                  </span>
                  <span
                    style={{
                      alignSelf: 'center',
                      fontSize: '11px',
                      fontWeight: 700,
                      color: ok ? '#059669' : falta ? '#dc2626' : '#b45309',
                      background: ok
                        ? 'rgba(16, 185, 129, 0.12)'
                        : falta
                          ? 'rgba(239, 68, 68, 0.12)'
                          : 'rgba(245, 158, 11, 0.14)',
                      padding: '3px 10px',
                      borderRadius: '20px',
                      marginTop: '2px',
                    }}
                  >
                    {ok
                      ? 'Confere'
                      : `${falta ? 'Falta' : 'Sobra'} ${litros(Math.abs(Number(f.diferenca_fisica)))} (${Math.abs(Number(f.diferenca_fisica_pct)).toLocaleString('pt-BR')}%)`}
                  </span>
                  {f.ajuste_movimentacao_id && (
                    <span className="sub-meta" style={{ fontSize: '11px' }}>
                      estoque ajustado
                    </span>
                  )}
                  {!f.ajuste_movimentacao_id && f.ocorrencia_em && (
                    <span className="sub-meta" style={{ fontSize: '11px' }}>
                      ocorrência registrada
                    </span>
                  )}
                </div>
              );
            },
            align: 'center' as const,
          },
        ]}
        actions={(f: FechamentoBomba) => (
          <div className="modern-actions">
            {podeEscrever && ehUltimoDoTanque(f) && (
              <button className="action-dot edit" title="Editar" onClick={() => abrir(f)}>
                <Edit3 size={18} />
              </button>
            )}
            {podeEscrever &&
              (f.situacao_fisica === 'FALTA' || f.situacao_fisica === 'SOBRA') &&
              !f.ajuste_movimentacao_id && (
                <button
                  className="action-dot edit"
                  title="Gerar ajuste de estoque pela diferença do tanque"
                  disabled={isAjustando}
                  onClick={() => void ajustar(f)}
                >
                  <Wrench size={18} />
                </button>
              )}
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
        item={emEdicao}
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
  item: FechamentoBomba | null;
  tanques: { id: string; nome: string }[];
  fechamentos: FechamentoBomba[];
  onClose: () => void;
  onSubmit: (d: DadosFechamentoBomba) => void;
}> = ({ isOpen, isSaving, item, tanques, fechamentos, onClose, onSubmit }) => {
  const hoje = hojeBrasilia();
  const [tanque, setTanque] = useState(item?.deposito_id || '');
  const [inicio, setInicio] = useState(item?.data_inicio || '');
  const [fim, setFim] = useState(item?.data_fim || hoje);
  const [leituraIni, setLeituraIni] = useState(item ? String(item.leitura_inicial) : '');
  const [leituraFim, setLeituraFim] = useState(item ? String(item.leitura_final) : '');
  const [observacao, setObservacao] = useState(item?.observacao || '');
  const [produto, setProduto] = useState(item?.produto_id || '');
  const [saldoMedido, setSaldoMedido] = useState(
    item?.saldo_fisico !== null && item?.saldo_fisico !== undefined ? String(item.saldo_fisico) : ''
  );
  const { data: produtos = [] } = useProdutosDoTanque(tanque);

  const anterior = useMemo(
    () =>
      fechamentos
        .filter((f) => f.deposito_id === tanque && f.id !== item?.id)
        .sort((a, b) => b.data_fim.localeCompare(a.data_fim))[0],
    [fechamentos, tanque, item]
  );
  const produtoEscolhido = produto || (produtos.length === 1 ? produtos[0].id : '');
  const saldoSistemaHoje = produtos.find((p) => p.id === produtoEscolhido)?.saldo;

  // Começa de onde o último fechamento do tanque parou (a sequência é conferida no servidor).
  const escolherTanque = (id: string) => {
    setTanque(id);
    setProduto('');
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
  const sequenciaQuebrada =
    !!anterior &&
    ((leituraIni !== '' && Number(leituraIni) !== Number(anterior.leitura_final)) ||
      (inicio !== '' && inicio !== somaDia(anterior.data_fim, 1)));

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
    if (saldoMedido !== '' && !produtoEscolhido) {
      toast.error('Escolha qual combustível foi medido no tanque.');
      return;
    }
    if (sequenciaQuebrada && !observacao.trim()) {
      toast.error(
        `Este fechamento não continua o anterior (${formatDateBR(anterior!.data_fim)}, leitura ${Number(anterior!.leitura_final).toLocaleString('pt-BR')}). Se houve troca de bomba ou do medidor, explique nas observações.`
      );
      return;
    }
    onSubmit({
      id: item?.id,
      deposito_id: tanque,
      data_inicio: inicio,
      data_fim: fim,
      leitura_inicial: Number(leituraIni),
      leitura_final: Number(leituraFim),
      observacao: observacao.trim() || null,
      produto_id: produtoEscolhido || null,
      saldo_fisico: saldoMedido === '' ? null : Number(saldoMedido),
    });
  };

  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={handleSubmit}
      title={item ? 'Editar fechamento da bomba' : 'Novo fechamento da bomba'}
      subtitle="Leitura do medidor da bomba e saldo medido no tanque."
      icon={Fuel}
      loading={isSaving}
      submitLabel={item ? 'Salvar alterações' : 'Registrar fechamento'}
      iconSubmit={Check}
    >
      <section className="tauze-form-section" style={{ marginBottom: 0 }}>
        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
            <label className="tauze-label">Tanque</label>
            {item ? (
              <input className="tauze-input" value={item.deposito_nome} readOnly disabled />
            ) : (
              <SearchableSelect
                value={tanque}
                onChange={(v: any) => escolherTanque(v)}
                options={tanques.map((t) => ({ value: t.id, label: t.nome }))}
                placeholder="Selecione o tanque..."
              />
            )}
            {tanques.length === 0 && (
              <span style={{ fontSize: '12px', color: '#b45309' }}>
                Nenhum tanque cadastrado. Cadastre um depósito do tipo Tanque no Estoque.
              </span>
            )}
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
            <CampoNumero
              className="tauze-input"
              casas={1}
              min="0"
              value={leituraIni}
              onChange={(e) => setLeituraIni(e.target.value)}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Leitura final da bomba</label>
            <CampoNumero
              className="tauze-input"
              casas={1}
              min="0"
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
          {sequenciaQuebrada && (
            <div
              className="tauze-field-group"
              style={{ gridColumn: '1 / -1', fontSize: '12px', fontWeight: 600, color: '#b45309' }}
            >
              Não continua o fechamento anterior (terminou em {formatDateBR(anterior!.data_fim)},
              leitura {Number(anterior!.leitura_final).toLocaleString('pt-BR')}). Só é aceito com a
              explicação nas observações (troca de bomba ou do medidor) e por quem tem permissão de
              exclusão em Frota.
            </div>
          )}
          <div className="tauze-field-group">
            <label className="tauze-label">Combustível medido</label>
            <SearchableSelect
              value={produtoEscolhido}
              onChange={(v: any) => setProduto(v)}
              options={produtos.map((p) => ({ value: p.id, label: p.nome }))}
              placeholder={tanque ? 'Selecione...' : 'Escolha o tanque'}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Saldo medido no tanque (L)</label>
            <CampoNumero
              className="tauze-input"
              casas={1}
              min="0"
              placeholder="Régua ou visor do tanque"
              value={saldoMedido}
              onChange={(e) => setSaldoMedido(e.target.value)}
            />
            {saldoSistemaHoje !== undefined && (
              <span style={{ fontSize: '12px', color: 'hsl(var(--text-muted))' }}>
                O sistema tem hoje {litros(saldoSistemaHoje)} neste tanque.
              </span>
            )}
          </div>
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
