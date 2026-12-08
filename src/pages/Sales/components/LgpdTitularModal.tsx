import React, { useCallback, useEffect, useState } from 'react';
import { ShieldCheck, Download, UserX } from 'lucide-react';
import toast from 'react-hot-toast';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { supabase } from '../../../lib/supabase';
import { useConfirm } from '../../../contexts/ConfirmContext';

interface Titular {
  id: string;
  nome: string;
}

const BASES = [
  { value: 'EXECUCAO_CONTRATO', label: 'Execução de contrato' },
  { value: 'CONSENTIMENTO', label: 'Consentimento do titular' },
  { value: 'OBRIGACAO_LEGAL', label: 'Obrigação legal (ex.: fiscal)' },
  { value: 'LEGITIMO_INTERESSE', label: 'Legítimo interesse' },
  { value: 'PROTECAO_CREDITO', label: 'Proteção ao crédito' },
];

interface Registro {
  finalidade: string;
  base_legal: string;
  concedido: boolean;
  observacao: string | null;
  registrado_em: string;
}

/** Privacidade do titular (LGPD): registrar base legal/consentimento, exportar os dados e anonimizar. Só administrador. */
export const LgpdTitularModal: React.FC<{
  titular: Titular | null;
  onClose: () => void;
  onAnonimizado?: () => void;
  /** Quando preenchido, o painel só mostra o aviso e não chama o servidor (ex.: tenant visualizado ≠ tenant do perfil). */
  bloqueio?: string | null;
}> = ({ titular, onClose, onAnonimizado, bloqueio }) => {
  const { confirm } = useConfirm();
  const [registros, setRegistros] = useState<Registro[]>([]);
  const [finalidade, setFinalidade] = useState('');
  const [base, setBase] = useState('EXECUCAO_CONTRATO');
  const [concedido, setConcedido] = useState(true);
  const [obs, setObs] = useState('');
  const [ocupado, setOcupado] = useState(false);

  const carregar = useCallback(async (id: string) => {
    const { data, error } = await (supabase as any).rpc('lgpd_exportar_parceiro', {
      p_parceiro_id: id,
    });
    if (error) {
      toast.error(error.message || 'Não foi possível carregar os dados do titular.');
      return;
    }
    setRegistros(data?.consentimentos ?? []);
  }, []);

  useEffect(() => {
    if (titular && !bloqueio) {
      // eslint-disable-next-line react-hooks/set-state-in-effect -- carrega os registros ao abrir o painel
      void carregar(titular.id);
    }
  }, [titular, bloqueio, carregar]);

  if (!titular) {
    return null;
  }

  const registrar = async () => {
    if (finalidade.trim().length < 3) {
      toast.error('Descreva a finalidade (ex.: cadastro de fornecedor, envio de cotações).');
      return;
    }
    setOcupado(true);
    const { error } = await (supabase as any).rpc('lgpd_registrar_consentimento', {
      p_parceiro_id: titular.id,
      p_finalidade: finalidade,
      p_base_legal: base,
      p_concedido: concedido,
      p_observacao: obs,
    });
    setOcupado(false);
    if (error) {
      toast.error(error.message || 'Não foi possível registrar.');
      return;
    }
    toast.success('Registro salvo.');
    setFinalidade('');
    setObs('');
    await carregar(titular.id);
  };

  const exportar = async () => {
    setOcupado(true);
    const { data, error } = await (supabase as any).rpc('lgpd_exportar_parceiro', {
      p_parceiro_id: titular.id,
    });
    setOcupado(false);
    if (error) {
      toast.error(error.message || 'Não foi possível exportar.');
      return;
    }
    const blob = new Blob([JSON.stringify(data, null, 2)], { type: 'application/json' });
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url;
    a.download = `dados-titular-${titular.id.slice(0, 8)}.json`;
    a.click();
    URL.revokeObjectURL(url);
  };

  const anonimizar = async () => {
    const ok = await confirm({
      title: 'Anonimizar este titular?',
      description:
        'Nome, documento, contato, endereço e dados bancários serão apagados e NÃO podem ser recuperados. ' +
        'Contas, pedidos e notas continuam ligados ao registro; notas fiscais já emitidas mantêm os dados do momento (guarda legal).',
      confirmText: 'Anonimizar',
      cancelText: 'Cancelar',
      variant: 'danger',
    });
    if (!ok) {
      return;
    }
    setOcupado(true);
    const { data, error } = await (supabase as any).rpc('lgpd_anonimizar_parceiro', {
      p_parceiro_id: titular.id,
      p_motivo: 'Solicitação do titular (LGPD, art. 18)',
    });
    setOcupado(false);
    if (error) {
      toast.error(error.message || 'Não foi possível anonimizar.');
      return;
    }
    if (data?.agendado) {
      const quando = new Date(`${data.liberar_em}T12:00:00`).toLocaleDateString('pt-BR');
      toast.success(
        `Guarda legal do rastreamento (SISBOV, 5 anos): a anonimização ficou agendada para ${quando}.`,
        { duration: 8000 }
      );
      onClose();
      return;
    }
    toast.success('Titular anonimizado.');
    onAnonimizado?.();
    onClose();
  };

  return (
    <SidePanel
      isOpen
      onClose={onClose}
      title="Privacidade do titular"
      subtitle={titular.nome}
      icon={ShieldCheck}
      hideSubmit
      size="620px"
    >
      <div style={{ gridColumn: 'span 4', display: 'flex', flexDirection: 'column', gap: 20 }}>
        {bloqueio ? (
          <p role="alert" style={{ fontSize: 14 }}>
            {bloqueio}
          </p>
        ) : null}
        {!bloqueio && (
          <>
            <section>
              <h4 style={{ margin: '0 0 8px' }}>Base legal e consentimento</h4>
              {registros.length === 0 ? (
                <p style={{ fontSize: 13, color: 'hsl(var(--muted-foreground))' }}>
                  Nenhum registro ainda.
                </p>
              ) : (
                <div style={{ display: 'grid', gap: 6, fontSize: 13 }}>
                  {registros.map((r) => (
                    <div key={`${r.registrado_em}-${r.finalidade}`}>
                      <strong>{r.finalidade}</strong> ·{' '}
                      {BASES.find((b) => b.value === r.base_legal)?.label ?? r.base_legal} ·{' '}
                      {r.concedido ? 'concedido' : 'não concedido / revogado'}
                      {r.observacao ? ` · ${r.observacao}` : ''}
                    </div>
                  ))}
                </div>
              )}
              <div className="tauze-input-grid grid-col-2" style={{ marginTop: 12 }}>
                <div className="tauze-field-group">
                  <label className="tauze-label" htmlFor="lgpd-fin">
                    Finalidade
                  </label>
                  <input
                    id="lgpd-fin"
                    className="tauze-input"
                    value={finalidade}
                    onChange={(e) => setFinalidade(e.target.value)}
                  />
                </div>
                <div className="tauze-field-group">
                  <label className="tauze-label" htmlFor="lgpd-base">
                    Base legal
                  </label>
                  <select
                    id="lgpd-base"
                    className="tauze-input"
                    value={base}
                    onChange={(e) => setBase(e.target.value)}
                  >
                    {BASES.map((b) => (
                      <option key={b.value} value={b.value}>
                        {b.label}
                      </option>
                    ))}
                  </select>
                </div>
                <div className="tauze-field-group">
                  <label className="tauze-label" htmlFor="lgpd-obs">
                    Observação (opcional)
                  </label>
                  <input
                    id="lgpd-obs"
                    className="tauze-input"
                    value={obs}
                    onChange={(e) => setObs(e.target.value)}
                  />
                </div>
                <div className="tauze-field-group" style={{ justifyContent: 'flex-end' }}>
                  <label className="tauze-label" htmlFor="lgpd-conc">
                    <input
                      id="lgpd-conc"
                      type="checkbox"
                      checked={concedido}
                      onChange={(e) => setConcedido(e.target.checked)}
                    />{' '}
                    Concedido
                  </label>
                </div>
              </div>
              <button
                type="button"
                className="primary-btn"
                disabled={ocupado}
                onClick={registrar}
                style={{ marginTop: 10 }}
              >
                Registrar
              </button>
            </section>

            <section style={{ display: 'flex', gap: 12, flexWrap: 'wrap' }}>
              <button
                type="button"
                className="glass-btn secondary"
                disabled={ocupado}
                onClick={exportar}
              >
                <Download size={16} /> Exportar dados do titular (JSON)
              </button>
              <button
                type="button"
                className="glass-btn secondary"
                disabled={ocupado}
                onClick={anonimizar}
              >
                <UserX size={16} /> Anonimizar cadastro
              </button>
            </section>
            <p style={{ fontSize: 12, color: 'hsl(var(--muted-foreground))' }}>
              A anonimização é recusada se houver conta a pagar ou a receber em aberto com este
              titular. Se o titular vendeu animais rastreados (brinco eletrônico), os dados ficam
              guardados por 5 anos após a baixa do último animal (IN MAPA 51/2018) e a anonimização
              é agendada para depois desse prazo.
            </p>
          </>
        )}
      </div>
    </SidePanel>
  );
};
