import { concordar } from '../../../lib/concordar';
import React, { useMemo, useState } from 'react';
import toast from 'react-hot-toast';
import {
  Archive,
  Check,
  Edit3,
  FileText,
  Paperclip,
  Plus,
  RefreshCw,
  RotateCcw,
  Search,
  Trash2,
} from 'lucide-react';
import { ModernTable } from '../../../components/DataTable/ModernTable';
import { EmptyState } from '../../../components/Feedback/EmptyState';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { SearchableSelect } from '../../../components/Forms/SearchableSelect';
import { useConfirm } from '../../../contexts/ConfirmContext';
import { usePermissions } from '../../../hooks/usePermissions';
import { formatDateBR } from '../../../utils/date';
import { supabase } from '../../../lib/supabase';
import {
  ContaPagarCampos,
  contaPagarInicial,
  faltaNaContaPagar,
  type DadosContaPagar,
} from '../../../components/Forms/ContaPagarCampos';
import { useOperators } from '../hooks/useOperators';
import {
  SITUACAO_DOCUMENTO,
  TIPOS_DOCUMENTO,
  useDocuments,
  useMaquinasOpcoes,
  type DadosDocumento,
  type DocumentoFrota,
  type TipoDocumento,
} from '../hooks/useFleetControls';
import { CampoMoeda } from '../../../components/Form/CampoNumero';

const diasTexto = (d: number) =>
  d < 0
    ? `venceu há ${Math.abs(d)} ${Math.abs(d) === 1 ? 'dia' : 'dias'}`
    : d === 0
      ? 'vence hoje'
      : `faltam ${d} ${d === 1 ? 'dia' : 'dias'}`;

/** Licenciamento, seguro, tacógrafo e garantia de cada máquina, com aviso de vencimento. */
export const Documents: React.FC = () => {
  const {
    documentos,
    loading,
    saveDocument,
    renewDocument,
    isSaving,
    toggleDocument,
    deleteDocument,
  } = useDocuments();
  const { maquinas } = useMaquinasOpcoes();
  const { confirm } = useConfirm();
  const { can } = usePermissions();
  const podeEscrever = can('frota', 'write');
  const podeExcluir = can('frota', 'delete');

  const [busca, setBusca] = useState('');
  const [aberto, setAberto] = useState(false);
  const [emEdicao, setEmEdicao] = useState<DocumentoFrota | null>(null);
  const [chave, setChave] = useState(0);
  const [renovando, setRenovando] = useState(false);

  const linhas = useMemo(() => {
    const t = busca.trim().toLowerCase();
    return documentos.filter(
      (d) =>
        !t ||
        (d.maquina_nome || d.operador_nome || '').toLowerCase().includes(t) ||
        (d.maquina_placa || '').toLowerCase().includes(t) ||
        (d.numero || '').toLowerCase().includes(t) ||
        TIPOS_DOCUMENTO[d.tipo].toLowerCase().includes(t)
    );
  }, [documentos, busca]);
  const vencidos = documentos.filter((d) => d.ativo && d.situacao === 'VENCIDO').length;
  const aVencer = documentos.filter((d) => d.ativo && d.situacao === 'VENCE_EM_BREVE').length;

  const abrir = (d: DocumentoFrota | null, renovar = false) => {
    setRenovando(renovar);
    setEmEdicao(d);
    setChave((n) => n + 1);
    setAberto(true);
  };

  const abrirArquivo = async (d: DocumentoFrota) => {
    if (!d.arquivo_path) {
      return;
    }
    const { data, error } = await supabase.storage
      .from('frota-documentos')
      .createSignedUrl(d.arquivo_path, 120);
    if (error || !data?.signedUrl) {
      toast.error('Não foi possível abrir o arquivo.');
      return;
    }
    window.open(data.signedUrl, '_blank', 'noopener');
  };

  const excluir = async (d: DocumentoFrota) => {
    const ok = await confirm({
      title: 'Excluir documento',
      description: `${TIPOS_DOCUMENTO[d.tipo]} de ${d.maquina_nome || d.operador_nome} sai do histórico${d.conta_pagar_id ? ' e a conta a pagar dele também é removida (se ainda não foi paga)' : ''}. Para só tirar dos avisos (documento substituído por um novo), use Arquivar.`,
      confirmText: 'Excluir',
      cancelText: 'Voltar',
      variant: 'danger',
    });
    if (ok) {
      deleteDocument(d.id);
    }
  };

  return (
    <div className="fleet-documents">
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
          Licenciamento, seguro, tacógrafo e garantia de cada máquina, com aviso antes de vencer.
          {(vencidos > 0 || aVencer > 0) && (
            <strong style={{ color: vencidos > 0 ? '#dc2626' : '#b45309', marginLeft: '6px' }}>
              {vencidos > 0 ? concordar(`${vencidos} vencido(s)`) : ''}
              {vencidos > 0 && aVencer > 0 ? ' · ' : ''}
              {aVencer > 0 ? `${aVencer} vencendo em 30 dias` : ''}
            </strong>
          )}
        </div>
        <div className="tauze-search-wrapper" style={{ minWidth: '200px' }}>
          <Search size={18} className="s-icon" />
          <input
            className="tauze-search-input"
            placeholder="Buscar documento ou máquina..."
            value={busca}
            onChange={(e) => setBusca(e.target.value)}
          />
        </div>
        {podeEscrever && (
          <button type="button" className="primary-btn" onClick={() => abrir(null)}>
            <Plus size={16} /> Novo documento
          </button>
        )}
      </div>

      <ModernTable
        data={linhas}
        loading={loading}
        hideHeader={true}
        emptyState={
          <EmptyState
            title="Nenhum documento cadastrado"
            description="Cadastre o licenciamento, o seguro, a aferição do tacógrafo e a garantia das máquinas para ser avisado antes de vencer."
            actionLabel={podeEscrever ? 'Novo documento' : undefined}
            onAction={podeEscrever ? () => abrir(null) : undefined}
            icon={FileText}
          />
        }
        columns={[
          {
            header: 'Máquina',
            accessor: (d: DocumentoFrota) => (
              <div
                style={{
                  display: 'flex',
                  flexDirection: 'column',
                  textAlign: 'left',
                  opacity: d.ativo ? 1 : 0.55,
                }}
              >
                <span style={{ fontWeight: 800 }}>{d.maquina_nome || d.operador_nome}</span>
                <span className="sub-meta" style={{ fontSize: '11px' }}>
                  {d.operador_id && !d.maquina_id ? 'Operador' : d.maquina_placa || 'Sem placa'}
                  {!d.ativo ? ' · arquivado' : ''}
                </span>
              </div>
            ),
            align: 'left' as const,
          },
          {
            header: 'Documento',
            accessor: (d: DocumentoFrota) => (
              <div style={{ display: 'flex', flexDirection: 'column', textAlign: 'center' }}>
                <span style={{ fontWeight: 700 }}>{TIPOS_DOCUMENTO[d.tipo]}</span>
                <span className="sub-meta" style={{ fontSize: '11px' }}>
                  {[d.numero, d.emissor].filter(Boolean).join(' · ') || '—'}
                </span>
              </div>
            ),
            align: 'center' as const,
          },
          {
            header: 'Validade',
            accessor: (d: DocumentoFrota) => (
              <div style={{ display: 'flex', flexDirection: 'column', textAlign: 'center' }}>
                <span style={{ fontWeight: 700 }}>{formatDateBR(d.validade)}</span>
                {d.ativo && (
                  <span className="sub-meta" style={{ fontSize: '11px' }}>
                    {diasTexto(d.dias)}
                  </span>
                )}
              </div>
            ),
            align: 'center' as const,
          },
          {
            header: 'Situação',
            accessor: (d: DocumentoFrota) => {
              if (!d.ativo) {
                return <span className="sub-meta">Arquivado</span>;
              }
              const s = SITUACAO_DOCUMENTO[d.situacao];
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
        actions={(d: DocumentoFrota) => (
          <div className="modern-actions">
            {podeEscrever && (
              <button className="action-dot edit" title="Editar" onClick={() => abrir(d)}>
                <Edit3 size={18} />
              </button>
            )}
            {d.arquivo_path && (
              <button className="action-dot" title="Abrir arquivo" onClick={() => abrirArquivo(d)}>
                <Paperclip size={18} />
              </button>
            )}
            {podeEscrever && d.ativo && (
              <button className="action-dot" title="Renovar" onClick={() => abrir(d, true)}>
                <RefreshCw size={18} />
              </button>
            )}
            {podeEscrever && (
              <button
                className="action-dot"
                title={d.ativo ? 'Arquivar' : 'Reativar'}
                onClick={() => toggleDocument({ id: d.id, ativo: !d.ativo })}
              >
                {d.ativo ? <Archive size={18} /> : <RotateCcw size={18} />}
              </button>
            )}
            {podeExcluir && (
              <button className="action-dot delete" title="Excluir" onClick={() => excluir(d)}>
                <Trash2 size={18} />
              </button>
            )}
          </div>
        )}
      />

      <DocumentForm
        key={`doc-${chave}`}
        isOpen={aberto}
        item={emEdicao}
        renovando={renovando}
        isSaving={isSaving}
        maquinas={maquinas.map((m) => ({
          value: m.id,
          label: m.placa ? `${m.nome} (${m.placa})` : m.nome,
        }))}
        onClose={() => setAberto(false)}
        onSubmit={(d) =>
          renovando && emEdicao
            ? renewDocument({ ...d, renovaId: emEdicao.id }, { onSuccess: () => setAberto(false) })
            : saveDocument(d, { onSuccess: () => setAberto(false) })
        }
      />
    </div>
  );
};

const DocumentForm: React.FC<{
  isOpen: boolean;
  item: DocumentoFrota | null;
  renovando: boolean;
  isSaving: boolean;
  maquinas: { value: string; label: string }[];
  onClose: () => void;
  onSubmit: (d: DadosDocumento) => void;
}> = ({ isOpen, item, renovando, isSaving, maquinas, onClose, onSubmit }) => {
  const { operadores } = useOperators();
  const [alvo, setAlvo] = useState<'MAQUINA' | 'OPERADOR'>(
    item && !item.maquina_id && item.operador_id ? 'OPERADOR' : 'MAQUINA'
  );
  const [operador, setOperador] = useState(item?.operador_id || '');
  const [arquivo, setArquivo] = useState<File | null>(null);
  const [gerarConta, setGerarConta] = useState(false);
  const [conta, setConta] = useState<DadosContaPagar>(contaPagarInicial());
  const [maquina, setMaquina] = useState(item?.maquina_id || '');
  const [tipo, setTipo] = useState<TipoDocumento>(item?.tipo || 'LICENCIAMENTO');
  const [numero, setNumero] = useState(item?.numero || '');
  const [emissor, setEmissor] = useState(item?.emissor || '');
  const [emissao, setEmissao] = useState(renovando ? '' : item?.data_emissao || '');
  const [validade, setValidade] = useState(renovando ? '' : item?.validade || '');
  const [valor, setValor] = useState(item?.valor != null ? String(item.valor) : '');
  const [observacao, setObservacao] = useState(item?.observacao || '');

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    if (alvo === 'MAQUINA' && !maquina) {
      toast.error('Escolha a máquina do documento.');
      return;
    }
    if (alvo === 'OPERADOR' && !operador) {
      toast.error('Escolha o operador do documento.');
      return;
    }
    if (arquivo && arquivo.size > 10 * 1024 * 1024) {
      toast.error('O arquivo passa de 10 MB.');
      return;
    }
    if (gerarConta) {
      if (!valor || Number(valor) <= 0) {
        toast.error('Informe o valor do documento para gerar a conta a pagar.');
        return;
      }
      const falta = faltaNaContaPagar(conta, 'o fornecedor (seguradora, órgão)');
      if (falta) {
        toast.error(falta);
        return;
      }
    }
    if (!validade) {
      toast.error('Informe a validade do documento.');
      return;
    }
    if (validade < '1990-01-01') {
      toast.error('A validade não parece correta.');
      return;
    }
    if (emissao && emissao > validade) {
      toast.error('A emissão não pode ser depois da validade.');
      return;
    }
    if (valor !== '' && Number(valor) < 0) {
      toast.error('O valor não pode ser negativo.');
      return;
    }
    onSubmit({
      id: item?.id,
      maquina_id: alvo === 'MAQUINA' ? maquina : null,
      operador_id: alvo === 'OPERADOR' ? operador : null,
      arquivo,
      conta: gerarConta ? conta : null,
      tipo,
      numero: numero.trim() || null,
      emissor: emissor.trim() || null,
      data_emissao: emissao || null,
      validade,
      valor: valor === '' ? null : Number(valor),
      observacao: observacao.trim() || null,
    });
  };

  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={handleSubmit}
      title={renovando ? 'Renovar documento' : item ? 'Editar documento' : 'Novo documento'}
      subtitle="Licenciamento, IPVA, seguro, RNTRC, tacógrafo, inspeção, treinamento ou garantia."
      icon={FileText}
      loading={isSaving}
      submitLabel={renovando ? 'Renovar' : item ? 'Salvar alterações' : 'Cadastrar'}
      iconSubmit={Check}
    >
      <section className="tauze-form-section" style={{ marginBottom: 0 }}>
        <div className="tauze-input-grid grid-col-2">
          {!item && (
            <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
              <label className="tauze-label">Documento de</label>
              <SearchableSelect
                value={alvo}
                onChange={(v: any) => setAlvo(v)}
                options={[
                  { value: 'MAQUINA', label: 'Máquina ou veículo' },
                  { value: 'OPERADOR', label: 'Operador (toxicológico, treinamento...)' },
                ]}
              />
            </div>
          )}
          <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
            <label className="tauze-label">{alvo === 'MAQUINA' ? 'Máquina' : 'Operador'}</label>
            {alvo === 'MAQUINA' ? (
              <SearchableSelect
                value={maquina}
                onChange={(v: any) => setMaquina(v)}
                options={maquinas}
                placeholder="Selecione a máquina..."
              />
            ) : (
              <SearchableSelect
                value={operador}
                onChange={(v: any) => setOperador(v)}
                options={operadores.map((o) => ({ value: o.id, label: o.nome }))}
                placeholder="Selecione o operador..."
              />
            )}
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Tipo</label>
            <SearchableSelect
              value={tipo}
              onChange={(v: any) => setTipo(v)}
              options={Object.entries(TIPOS_DOCUMENTO).map(([value, label]) => ({ value, label }))}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Número / apólice</label>
            <input
              className="tauze-input"
              value={numero}
              onChange={(e) => setNumero(e.target.value)}
            />
          </div>
          <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
            <label className="tauze-label">Emissor (seguradora, órgão, fabricante)</label>
            <input
              className="tauze-input"
              value={emissor}
              onChange={(e) => setEmissor(e.target.value)}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Emissão</label>
            <input
              className="tauze-input"
              type="date"
              value={emissao}
              onChange={(e) => setEmissao(e.target.value)}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Validade</label>
            <input
              className="tauze-input"
              type="date"
              value={validade}
              onChange={(e) => setValidade(e.target.value)}
            />
          </div>
          <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
            <label className="tauze-label">Valor pago (prêmio ou taxa), R$</label>
            <CampoMoeda
              className="tauze-input"
              min="0"
              value={valor}
              onChange={(e) => setValor(e.target.value)}
            />
          </div>
          <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
            <label className="tauze-label">
              Arquivo (CRLV, apólice, laudo; PDF ou imagem até 10 MB)
              {item?.arquivo_path && !arquivo ? ' — já há um arquivo anexado' : ''}
            </label>
            <input
              className="tauze-input"
              type="file"
              accept="application/pdf,image/*"
              onChange={(e) => setArquivo(e.target.files?.[0] ?? null)}
            />
          </div>
          {!renovando && !item?.conta_pagar_id && (
            <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
              <label className="tauze-label">
                <input
                  type="checkbox"
                  checked={gerarConta}
                  onChange={(e) => setGerarConta(e.target.checked)}
                />{' '}
                Gerar conta a pagar do valor
              </label>
              {gerarConta && (
                <ContaPagarCampos
                  valor={conta}
                  onChange={setConta}
                  rotuloFornecedor="Seguradora / órgão / fornecedor"
                  comDocumento
                />
              )}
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
