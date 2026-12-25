import React, { useEffect, useRef, useState } from 'react';
import { useLocation, useNavigate } from 'react-router-dom';
import { AlertTriangle, CloudOff, RefreshCw, Trash2, X } from 'lucide-react';
import { concordar } from '../../lib/concordar';
import { conferirSinal, useSemSinal, useServidorLento } from '../../lib/conexao';
import { useOfflineJobs } from '../../contexts/OfflineJobsContext';
import { useConfirm } from '../../contexts/ConfirmContext';
import { textoDaSituacao } from './textoDaSituacao';
import { useFilasDaFrota } from './useFilasDaFrota';
import {
  PendenciasContexto,
  usePendenciasDeEnvio,
  type PendenciaDeEnvio,
} from './pendenciasContexto';
import './PendenciasDeEnvio.css';

const quando = (iso: string) => {
  const d = new Date(iso);
  return Number.isNaN(d.getTime())
    ? ''
    : d.toLocaleString('pt-BR', {
        day: '2-digit',
        month: '2-digit',
        hour: '2-digit',
        minute: '2-digit',
      });
};

/**
 * Junta num lugar só tudo o que está guardado no aparelho: curral e máquinas (UX-07). Montado uma vez,
 * no Layout: é ele quem reenvia sozinho as filas das máquinas.
 */
export const PendenciasDeEnvioProvider: React.FC<{ children: React.ReactNode }> = ({
  children,
}) => {
  const { jobs, syncing, syncNow, discard, reopen } = useOfflineJobs();
  const frota = useFilasDaFrota();
  const semSinal = useSemSinal();
  const [aberta, setAberta] = useState(false);

  const itens: PendenciaDeEnvio[] = [
    ...jobs.map((j) => ({
      id: j.id,
      titulo: concordar(j.label),
      feitoEm: j.createdAt,
      tentativas: j.attempts,
      recusado: j.state === 'rejected',
      motivo: j.error,
      reenviar: () => (j.state === 'rejected' ? reopen(j.id) : syncNow()),
      descartar: () => discard(j.id),
    })),
    ...frota.itens,
  ].sort((a, b) => a.feitoEm.localeCompare(b.feitoEm));
  const recusados = itens.filter((i) => i.recusado).length;
  const aguardando = itens.length - recusados;

  const enviarTudo = () => {
    void conferirSinal();
    if (jobs.some((j) => j.state === 'pending')) {
      void syncNow();
    }
    frota.enviarTudo();
  };

  // o sinal voltou sem o aparelho avisar: não espera a próxima rodada
  const estavaSemSinal = useRef(semSinal);
  const enviarRef = useRef(enviarTudo);
  useEffect(() => {
    enviarRef.current = enviarTudo;
  });
  useEffect(() => {
    if (estavaSemSinal.current && !semSinal && aguardando > 0) {
      enviarRef.current();
    }
    estavaSemSinal.current = semSinal;
  }, [semSinal, aguardando]);

  return (
    <PendenciasContexto.Provider
      value={{
        itens,
        aguardando,
        recusados,
        semSinal,
        enviando: syncing,
        enviarTudo,
        aberta,
        setAberta,
      }}
    >
      {children}
    </PendenciasContexto.Provider>
  );
};

/** Faixa que aparece sem sinal ou com algo guardado, e a lista que ela abre. */
export const PendenciasDeEnvio: React.FC = () => {
  const { itens, aguardando, recusados, semSinal, enviando, enviarTudo, aberta, setAberta } =
    usePendenciasDeEnvio();
  const { confirm } = useConfirm();
  const navigate = useNavigate();
  const { pathname } = useLocation();
  const servidorLento = useServidorLento();

  useEffect(() => {
    if (!aberta) {
      return;
    }
    const aoTeclar = (e: KeyboardEvent) => {
      if (e.key === 'Escape') {
        setAberta(false);
      }
    };
    window.addEventListener('keydown', aoTeclar);
    return () => window.removeEventListener('keydown', aoTeclar);
  }, [aberta, setAberta]);

  const descartar = async (i: PendenciaDeEnvio) => {
    const ok = await confirm({
      title: 'Descartar lançamento',
      description:
        i.tentativas > 0 && !i.recusado
          ? `"${i.titulo}" já teve tentativa de envio, sem confirmação. Se ele não tiver chegado ao sistema, será perdido para sempre.`
          : `"${i.titulo}" não foi enviado e será perdido para sempre.`,
      confirmText: 'Descartar',
      cancelText: 'Manter',
      variant: 'danger',
    });
    if (ok) {
      await i.descartar();
    }
  };

  // o Modo Campo já mostra a situação no topo da tela
  const temFaixa =
    (semSinal || servidorLento || itens.length > 0) && !pathname.startsWith('/rebanho/campo');
  if (!temFaixa && !aberta) {
    return null;
  }

  return (
    <div className="pendencias-envio" data-testid="pendencias-envio">
      {aberta && (
        <div role="dialog" aria-label="Pendências de envio" className="pendencias-envio-lista">
          <div className="pendencias-envio-topo">
            <strong>Pendências de envio</strong>
            <button type="button" onClick={() => setAberta(false)} aria-label="Fechar">
              <X size={18} />
            </button>
          </div>
          {itens.length === 0 ? (
            <p>
              Nada guardado neste aparelho: tudo o que você lançou já está no sistema.
              {semSinal &&
                ' Você está sem sinal agora; os lançamentos de campo ficam aqui até ele voltar.'}
            </p>
          ) : (
            <p>
              Ficam guardados neste aparelho e sobem sozinhos quando o sinal voltar.
              {recusados > 0 && ' Os recusados esperam você corrigir ou descartar.'}
            </p>
          )}
          <ul>
            {itens.map((i) => (
              <li key={i.id} data-recusado={i.recusado || undefined}>
                <strong>{i.titulo}</strong>
                <span>
                  Feito em {quando(i.feitoEm)}
                  {i.tentativas > 0 && concordar(` · ${i.tentativas} tentativa(s) de envio`)}
                </span>
                {i.motivo && (
                  <span className="pendencias-envio-motivo">
                    {i.recusado ? 'Recusado: ' : 'Aguardando: '}
                    {i.motivo}
                  </span>
                )}
                <div>
                  <button type="button" className="secondary-btn" onClick={() => void i.reenviar()}>
                    <RefreshCw size={14} /> {i.recusado ? 'Tentar de novo' : 'Enviar'}
                  </button>
                  {i.recusado && i.corrigirEm && (
                    <button
                      type="button"
                      className="secondary-btn"
                      onClick={() => {
                        setAberta(false);
                        navigate(i.corrigirEm!);
                      }}
                    >
                      Abrir para corrigir
                    </button>
                  )}
                  <button type="button" className="secondary-btn" onClick={() => void descartar(i)}>
                    <Trash2 size={14} /> Descartar
                  </button>
                </div>
              </li>
            ))}
          </ul>
        </div>
      )}
      {temFaixa && (
        <div className="pendencias-envio-faixa" data-recusado={recusados > 0 || undefined}>
          <button
            type="button"
            className="pendencias-envio-abrir"
            onClick={() => setAberta(!aberta)}
            aria-expanded={aberta}
          >
            {recusados > 0 ? <AlertTriangle size={16} /> : <CloudOff size={16} />}
            <span role="status">
              {textoDaSituacao(semSinal, aguardando, recusados, servidorLento)}
            </span>
          </button>
          {aguardando > 0 && (
            <button
              type="button"
              onClick={enviarTudo}
              disabled={enviando}
              aria-label="Enviar agora"
              title="Enviar agora"
            >
              <RefreshCw size={16} className={enviando ? 'animate-spin' : ''} />
            </button>
          )}
        </div>
      )}
    </div>
  );
};
