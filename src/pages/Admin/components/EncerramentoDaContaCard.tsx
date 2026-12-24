import { concordar, quantos } from '../../../lib/concordar';
import React, { useEffect, useRef, useState } from 'react';
import toast from 'react-hot-toast';
import { Download, Loader2, ShieldAlert } from 'lucide-react';
import { supabase } from '../../../lib/supabase';
import {
  cancelarAssinatura,
  exportarTodosOsDados,
  simularCancelamento,
  type ExportacaoPronta,
} from '../../../utils/cobrancaCliente';
import {
  estadoDaConta,
  nomeConfere,
  tamanhoLegivel,
  textoDoCancelamento,
  type ResumoCancelamento,
  type SituacaoDaConta,
} from '../../../utils/encerramentoDaConta';
import { dataCurta } from '../../../utils/trocaDePlano';
import { ConfirmarAlteracaoModal } from './ConfirmarAlteracaoModal';

// PCT-02 · SAAS-10 — cancelar a assinatura, baixar todos os dados e encerrar a conta (LGPD).
// A tela só pergunta e mostra; as regras ficam no servidor (saas-cancel-subscription, tenant-export, tenant_agendar_exclusao).

interface Props {
  tenantId: string;
  /** Avisa a tela mãe para recarregar plano, vigência e faturas depois de uma mudança. */
  aoMudar?: () => void;
}

interface Linha extends SituacaoDaConta {
  nome: string | null;
}

export const EncerramentoDaContaCard: React.FC<Props> = ({ tenantId, aoMudar }) => {
  const [conta, setConta] = useState<Linha | null>(null);
  const [aberto, setAberto] = useState(false);

  const [resumo, setResumo] = useState<ResumoCancelamento | null>(null);
  const [erroResumo, setErroResumo] = useState<string | null>(null);
  const [confirmando, setConfirmando] = useState(false);
  const [cancelando, setCancelando] = useState(false);
  const sequencia = useRef(0);

  const [exportando, setExportando] = useState(false);
  const [exportacao, setExportacao] = useState<ExportacaoPronta | null>(null);

  const [digitado, setDigitado] = useState('');
  const [encerrando, setEncerrando] = useState(false);
  const [painelEncerrar, setPainelEncerrar] = useState(false);

  const [recarga, setRecarga] = useState(0);

  useEffect(() => {
    let vivo = true;
    (async () => {
      const { data } = await supabase
        .from('tenants')
        .select('nome, plano, status, settings, exclusao_agendada_para')
        .eq('id', tenantId)
        .maybeSingle();
      if (vivo && data) {
        setConta(data as Linha);
      }
    })();
    return () => {
      vivo = false;
    };
  }, [tenantId, recarga]);

  const estado = estadoDaConta(conta);
  const acessoAte = conta?.settings?.acesso_ate ? String(conta.settings.acesso_ate) : null;

  const depoisDeMudar = async () => {
    setRecarga((n) => n + 1);
    aoMudar?.();
  };

  const abrirCancelamento = async () => {
    const minha = ++sequencia.current;
    setResumo(null);
    setErroResumo(null);
    setConfirmando(true);
    try {
      const r = await simularCancelamento(tenantId);
      if (minha === sequencia.current) {
        setResumo(r);
      }
    } catch (e: any) {
      if (minha === sequencia.current) {
        setErroResumo(e?.message || 'Não foi possível calcular o cancelamento agora.');
      }
    }
  };

  const confirmarCancelamento = async () => {
    setCancelando(true);
    try {
      const r = await cancelarAssinatura(tenantId);
      toast.success(`Assinatura cancelada. Você usa o sistema até ${dataCurta(r.acesso_ate)}.`);
      setConfirmando(false);
      await depoisDeMudar();
    } catch (e: any) {
      toast.error(e?.message || 'Não foi possível cancelar agora.');
    } finally {
      setCancelando(false);
    }
  };

  const exportar = async () => {
    setExportando(true);
    try {
      const r = await exportarTodosOsDados(tenantId);
      setExportacao(r);
      if (r.tabelas_com_erro && r.tabelas_com_erro.length > 0) {
        toast.error(
          concordar(
            `O arquivo saiu sem ${r.tabelas_com_erro.length} tabela(s). Veja o LEIA-ME dentro do ZIP.`
          )
        );
      } else {
        toast.success('Seus dados estão prontos para baixar.');
      }
      const a = document.createElement('a');
      a.href = r.url;
      a.rel = 'noopener';
      a.download = 'meus-dados-tauze.zip';
      document.body.appendChild(a);
      a.click();
      a.remove();
    } catch (e: any) {
      toast.error(e?.message || 'Não foi possível gerar a exportação agora.');
    } finally {
      setExportando(false);
    }
  };

  const agendarExclusao = async () => {
    setEncerrando(true);
    try {
      const { data, error } = await supabase.rpc('tenant_agendar_exclusao', { p_nome: digitado });
      if (error) {
        throw new Error(error.message);
      }
      toast.success(
        `Exclusão agendada para ${dataCurta((data as any)?.exclusao_agendada_para)}. Até lá você pode desistir.`
      );
      setPainelEncerrar(false);
      setDigitado('');
      await depoisDeMudar();
    } catch (e: any) {
      toast.error(e?.message || 'Não foi possível agendar a exclusão.');
    } finally {
      setEncerrando(false);
    }
  };

  const desistirDaExclusao = async () => {
    setEncerrando(true);
    try {
      const { error } = await supabase.rpc('tenant_cancelar_exclusao');
      if (error) {
        throw new Error(error.message);
      }
      toast.success('A exclusão foi cancelada. Seus dados continuam guardados.');
      await depoisDeMudar();
    } catch (e: any) {
      toast.error(e?.message || 'Não foi possível cancelar a exclusão.');
    } finally {
      setEncerrando(false);
    }
  };

  const botao = (cor?: string): React.CSSProperties => ({
    display: 'inline-flex',
    alignItems: 'center',
    gap: 8,
    padding: '10px 16px',
    borderRadius: 10,
    border: `1px solid ${cor ?? 'hsl(var(--border))'}`,
    background: 'transparent',
    color: cor ?? 'hsl(var(--text-main))',
    fontWeight: 600,
    cursor: 'pointer',
  });

  if (!conta) {
    return null;
  }

  const resumoDaSituacao =
    estado === 'cancelando'
      ? `Assinatura cancelada. Você usa o sistema normalmente até ${dataCurta(acessoAte)}.`
      : estado === 'cancelada'
        ? 'Assinatura cancelada. A conta está só para consulta e exportação.'
        : estado === 'exclusao_agendada'
          ? `Exclusão da conta agendada para ${dataCurta(conta.exclusao_agendada_para)}.`
          : estado === 'trial'
            ? 'Você está no teste grátis.'
            : 'Assinatura ativa.';

  return (
    <section
      className="tauze-card"
      style={{ padding: 20, marginBottom: 24 }}
      aria-label="Conta e dados"
    >
      <button
        type="button"
        onClick={() => setAberto((v) => !v)}
        aria-expanded={aberto}
        style={{
          all: 'unset',
          cursor: 'pointer',
          display: 'flex',
          alignItems: 'center',
          gap: 10,
          width: '100%',
        }}
      >
        <ShieldAlert size={18} />
        <strong style={{ flex: 1 }}>Cancelar, exportar e encerrar a conta</strong>
        <span style={{ fontSize: 12, color: '#64748b', fontWeight: 600 }}>{resumoDaSituacao}</span>
      </button>

      {aberto && (
        <div style={{ marginTop: 16, display: 'grid', gap: 18 }}>
          <div style={{ display: 'grid', gap: 8 }}>
            <strong>Seus dados são seus</strong>
            <p style={{ margin: 0, color: '#64748b', fontSize: 13 }}>
              Baixe um arquivo ZIP com uma planilha (CSV) de cada cadastro e lançamento da sua
              empresa: animais, financeiro, estoque, notas e o resto. Funciona mesmo com a
              assinatura cancelada.
            </p>
            <div>
              <button type="button" style={botao()} onClick={exportar} disabled={exportando}>
                {exportando ? (
                  <Loader2 size={16} className="animate-spin" />
                ) : (
                  <Download size={16} />
                )}
                {exportando ? 'Preparando o arquivo…' : 'Exportar todos os meus dados'}
              </button>
            </div>
            {exportacao && (
              <p style={{ margin: 0, fontSize: 13 }}>
                Arquivo pronto ({tamanhoLegivel(exportacao.tamanho_bytes)},{' '}
                {quantos(exportacao.linhas, 'linha', 'linhas')} em {exportacao.tabelas} tabelas).{' '}
                <a href={exportacao.url} download="meus-dados-tauze.zip">
                  Baixar de novo
                </a>{' '}
                — o link vale até {new Date(exportacao.expira_em).toLocaleString('pt-BR')}.
              </p>
            )}
          </div>

          {(estado === 'ativa' || estado === 'cancelando') && (
            <div style={{ display: 'grid', gap: 8 }}>
              <strong>Assinatura</strong>
              {estado === 'ativa' ? (
                <>
                  <p style={{ margin: 0, color: '#64748b', fontSize: 13 }}>
                    Ao cancelar você continua usando o sistema até o fim do período que já pagou.
                    Depois, a conta fica só para consulta e para baixar os dados.
                  </p>
                  <div>
                    <button type="button" style={botao('#dc2626')} onClick={abrirCancelamento}>
                      Cancelar assinatura
                    </button>
                  </div>
                </>
              ) : (
                <p style={{ margin: 0, color: '#64748b', fontSize: 13 }}>
                  Para continuar depois dessa data, escolha um plano na aba Plano e faça o
                  pagamento: a conta volta ao normal assim que o pagamento é confirmado.
                </p>
              )}
            </div>
          )}

          {(estado === 'cancelada' || estado === 'trial') && (
            <div style={{ display: 'grid', gap: 8 }}>
              <strong>Encerrar a conta e apagar os dados</strong>
              <p style={{ margin: 0, color: '#64748b', fontSize: 13 }}>
                Apaga todos os dados da empresa e os logins dos usuários, sem volta. A exclusão é
                agendada para 30 dias; até lá você pode desistir. Baixe seus dados antes. As
                cobranças que fizemos a você ficam guardadas como exige a lei fiscal (veja a
                Política de Privacidade).
                {estado === 'trial' &&
                  ' Assim que você agendar, o teste grátis para e a conta fica só para consulta e exportação.'}
              </p>
              {!painelEncerrar ? (
                <div>
                  <button
                    type="button"
                    style={botao('#dc2626')}
                    onClick={() => setPainelEncerrar(true)}
                  >
                    Encerrar conta e apagar dados
                  </button>
                </div>
              ) : (
                <div style={{ display: 'grid', gap: 10, maxWidth: 440 }}>
                  <label className="tauze-label" htmlFor="encerrar-nome">
                    Para confirmar, digite o nome da empresa: <strong>{conta.nome}</strong>
                  </label>
                  <input
                    id="encerrar-nome"
                    className="tauze-input"
                    value={digitado}
                    onChange={(e) => setDigitado(e.target.value)}
                    autoComplete="off"
                  />
                  <div style={{ display: 'flex', gap: 10 }}>
                    <button
                      type="button"
                      style={botao()}
                      onClick={() => {
                        setPainelEncerrar(false);
                        setDigitado('');
                      }}
                      disabled={encerrando}
                    >
                      Voltar
                    </button>
                    <button
                      type="button"
                      style={{
                        ...botao('#dc2626'),
                        opacity: nomeConfere(digitado, conta.nome) ? 1 : 0.5,
                      }}
                      onClick={agendarExclusao}
                      disabled={!nomeConfere(digitado, conta.nome) || encerrando}
                    >
                      {encerrando ? 'Aguarde…' : 'Agendar exclusão em 30 dias'}
                    </button>
                  </div>
                </div>
              )}
            </div>
          )}

          {estado === 'exclusao_agendada' && (
            <div style={{ display: 'grid', gap: 8 }}>
              <strong>Exclusão agendada</strong>
              <p style={{ margin: 0, color: '#b91c1c', fontSize: 13 }}>
                Em {dataCurta(conta.exclusao_agendada_para)} todos os dados da empresa e os logins
                serão apagados, sem volta. Baixe seus dados agora, se ainda não baixou.
              </p>
              <div>
                <button
                  type="button"
                  style={botao()}
                  onClick={desistirDaExclusao}
                  disabled={encerrando}
                >
                  {encerrando ? 'Aguarde…' : 'Desistir da exclusão'}
                </button>
              </div>
            </div>
          )}
        </div>
      )}

      <ConfirmarAlteracaoModal
        isOpen={confirmando}
        texto={resumo ? textoDoCancelamento(resumo) : null}
        rotulo="Confirmar cancelamento da assinatura"
        tituloCalculando="Conferindo a sua assinatura…"
        tituloErro="Não foi possível cancelar"
        erro={erroResumo}
        carregando={cancelando}
        onConfirmar={confirmarCancelamento}
        onClose={() => {
          sequencia.current++;
          setConfirmando(false);
        }}
      />
    </section>
  );
};
