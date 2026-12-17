import React from 'react';
import { createPortal } from 'react-dom';
import { X } from 'lucide-react';
import { textoDaTroca, type SimulacaoTroca, type TextoDaTroca } from '../../../utils/trocaDePlano';

interface Props {
  isOpen: boolean;
  /** troca de plano (SAAS-09): o texto sai da simulação */
  simulacao?: SimulacaoTroca | null;
  /** outras confirmações (módulos extras, SAAS-08): o texto já vem pronto e tem prioridade sobre a simulação */
  texto?: TextoDaTroca | null;
  /** nome do diálogo para leitores de tela */
  rotulo?: string;
  tituloCalculando?: string;
  tituloErro?: string;
  /** erro ao simular (sem simulação não há o que confirmar) */
  erro?: string | null;
  /** Cupom de desconto (só no início de ciclo): o campo aparece quando informado e a simulação é de início de ciclo */
  cupom?: {
    valor: string;
    aoMudar: (valor: string) => void;
    aoAplicar: () => void;
    /** o que foi aplicado na última simulação (vazio = nenhum) */
    aplicado: string;
  };
  carregando: boolean;
  onConfirmar: () => void;
  onClose: () => void;
}

/**
 * Antes de qualquer cobrança, agendamento ou cancelamento, o cliente vê valor, data e o que passa do limite
 * (SAAS-09, troca de plano; SAAS-08, módulos extras).
 */
export const ConfirmarAlteracaoModal: React.FC<Props> = ({
  isOpen,
  simulacao,
  texto: textoPronto,
  rotulo = 'Confirmar troca de plano',
  tituloCalculando = 'Calculando a troca…',
  tituloErro = 'Não foi possível trocar de plano',
  erro,
  cupom,
  carregando,
  onConfirmar,
  onClose,
}) => {
  if (!isOpen) {
    return null;
  }
  const texto = textoPronto ?? (simulacao ? textoDaTroca(simulacao) : null);
  const mostrarCupom =
    !!cupom && !textoPronto && simulacao?.tipo === 'inicio' && !simulacao.bloqueio;
  const cupomRecusado = mostrarCupom && !!cupom?.aplicado && !!simulacao?.cupom_mensagem;
  const cupomPendente =
    mostrarCupom && cupom!.valor.trim().toUpperCase() !== cupom!.aplicado.trim().toUpperCase();
  return createPortal(
    <div
      role="dialog"
      aria-modal="true"
      aria-label={rotulo}
      style={{
        position: 'fixed',
        inset: 0,
        zIndex: 99999,
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'center',
        padding: 16,
        background: 'rgba(0,0,0,0.6)',
      }}
    >
      <div
        style={{
          width: '100%',
          maxWidth: 460,
          background: 'hsl(var(--bg-card))',
          border: '1px solid hsl(var(--border))',
          borderRadius: 20,
          overflow: 'hidden',
        }}
      >
        <div
          style={{
            padding: 24,
            display: 'flex',
            justifyContent: 'space-between',
            alignItems: 'flex-start',
            gap: 12,
          }}
        >
          <h3 style={{ margin: 0, fontSize: 18, fontWeight: 600, color: 'hsl(var(--text-main))' }}>
            {texto?.titulo ?? (erro ? tituloErro : tituloCalculando)}
          </h3>
          <button
            onClick={onClose}
            aria-label="Fechar"
            style={{
              background: 'transparent',
              border: 'none',
              cursor: 'pointer',
              color: 'hsl(var(--text-secondary))',
            }}
          >
            <X size={20} />
          </button>
        </div>
        <div style={{ padding: '0 24px 24px', display: 'grid', gap: 10 }}>
          {erro && (
            <p style={{ margin: 0, fontSize: 14, color: 'hsl(var(--text-secondary))' }}>{erro}</p>
          )}
          {texto?.linhas.map((l) => (
            <p key={l} style={{ margin: 0, fontSize: 14, color: 'hsl(var(--text-secondary))' }}>
              {l}
            </p>
          ))}
          {mostrarCupom && cupom && (
            <div style={{ display: 'grid', gap: 6, marginTop: 4 }}>
              <label
                htmlFor="cupom-de-desconto"
                style={{ fontSize: 13, color: 'hsl(var(--text-secondary))' }}
              >
                Tem um cupom de desconto?
              </label>
              <div style={{ display: 'flex', gap: 8 }}>
                <input
                  id="cupom-de-desconto"
                  value={cupom.valor}
                  maxLength={40}
                  autoComplete="off"
                  onChange={(e) => cupom.aoMudar(e.target.value.toUpperCase())}
                  onKeyDown={(e) => {
                    if (e.key === 'Enter' && cupomPendente && !carregando) {
                      e.preventDefault();
                      cupom.aoAplicar();
                    }
                  }}
                  placeholder="Digite o código"
                  style={{
                    flex: 1,
                    padding: '9px 12px',
                    borderRadius: 10,
                    border: '1px solid hsl(var(--border))',
                    background: 'transparent',
                    color: 'hsl(var(--text-main))',
                  }}
                />
                <button
                  type="button"
                  onClick={cupom.aoAplicar}
                  disabled={carregando || !cupomPendente}
                  style={{
                    padding: '9px 14px',
                    borderRadius: 10,
                    border: '1px solid hsl(var(--border))',
                    background: 'transparent',
                    color: 'hsl(var(--text-main))',
                    cursor: carregando || !cupomPendente ? 'not-allowed' : 'pointer',
                    opacity: carregando || !cupomPendente ? 0.5 : 1,
                  }}
                >
                  Aplicar
                </button>
              </div>
              {cupomRecusado && (
                <p
                  role="alert"
                  style={{ margin: 0, fontSize: 13, color: 'hsl(var(--danger, 0 70% 50%))' }}
                >
                  {simulacao?.cupom_mensagem}
                </p>
              )}
              {!cupomRecusado && cupom.aplicado && !cupomPendente && (
                <p style={{ margin: 0, fontSize: 13, color: 'hsl(var(--text-secondary))' }}>
                  Cupom {cupom.aplicado} aplicado.
                </p>
              )}
              {cupomPendente && cupom.valor.trim() && (
                <p style={{ margin: 0, fontSize: 13, color: 'hsl(var(--text-secondary))' }}>
                  Clique em Aplicar para ver o novo valor.
                </p>
              )}
            </div>
          )}
          <div style={{ display: 'flex', gap: 10, justifyContent: 'flex-end', marginTop: 8 }}>
            <button
              onClick={onClose}
              disabled={carregando}
              style={{
                padding: '10px 16px',
                borderRadius: 10,
                border: '1px solid hsl(var(--border))',
                background: 'transparent',
                color: 'hsl(var(--text-main))',
                cursor: 'pointer',
              }}
            >
              {texto?.podeConfirmar ? 'Voltar' : 'Fechar'}
            </button>
            {texto?.podeConfirmar && (
              <button
                onClick={onConfirmar}
                disabled={carregando || cupomRecusado || cupomPendente}
                style={{
                  padding: '10px 16px',
                  borderRadius: 10,
                  border: 'none',
                  background: 'hsl(var(--primary))',
                  color: 'hsl(var(--primary-foreground, 0 0% 100%))',
                  fontWeight: 600,
                  cursor: carregando ? 'wait' : 'pointer',
                  opacity: carregando || cupomRecusado || cupomPendente ? 0.6 : 1,
                }}
              >
                {carregando ? 'Aguarde…' : texto.rotuloConfirmar}
              </button>
            )}
          </div>
        </div>
      </div>
    </div>,
    document.body
  );
};
