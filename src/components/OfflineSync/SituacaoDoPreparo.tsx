import React, { useEffect, useState } from 'react';
import { AlertTriangle, CheckCircle2, ChevronDown, Download, WifiOff } from 'lucide-react';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { useTarefasDoCampo } from '../../hooks/useTarefasDoCampo';
import { useSemSinal } from '../../lib/conexao';
import { fmtSalvoEm, type CacheEntry } from '../../lib/offlineCache';
import {
  escopoDoPreparo,
  lerPreparo,
  prepararAgora,
  usePreparando,
  type Preparo,
} from '../../lib/preparoDoCampo';
import '../Campo/campo.css';

function textoDoPreparo(
  preparo: CacheEntry<Preparo> | null,
  preparando: boolean,
  semSinal: boolean
): string {
  if (preparando) {
    return 'Guardando os dados da fazenda neste aparelho…';
  }
  if (!preparo) {
    return semSinal
      ? 'Os dados desta fazenda ainda não foram guardados neste aparelho. Abra o sistema num lugar com sinal.'
      : 'Os dados desta fazenda vão ser guardados neste aparelho em instantes.';
  }
  const quando = fmtSalvoEm(preparo.savedAt);
  const faltam = preparo.data.falhas.length;
  if (faltam > 0) {
    return `Guardado em ${quando}, mas ${faltam === 1 ? 'faltou 1 lista' : `faltaram ${faltam} listas`}. O sistema tenta de novo sozinho.`;
  }
  return `Pronto para usar sem sinal. Dados de ${quando}.`;
}

/** Só a hora quando é de hoje; de outro dia, a data também. */
const quandoCurto = (iso: string): string =>
  new Date(iso).toDateString() === new Date().toDateString()
    ? new Date(iso).toLocaleTimeString('pt-BR', { hour: '2-digit', minute: '2-digit' })
    : fmtSalvoEm(iso);

function resumoDoPreparo(
  preparo: CacheEntry<Preparo> | null,
  preparando: boolean,
  semSinal: boolean
): string {
  if (preparando) {
    return 'Guardando os dados neste aparelho…';
  }
  if (!preparo) {
    return semSinal ? 'Sem sinal e sem dados guardados' : 'Dados ainda não guardados no aparelho';
  }
  const dados = `dados de ${quandoCurto(preparo.savedAt)}`;
  if (preparo.data.falhas.length > 0) {
    return `Faltou guardar uma parte, ${dados}`;
  }
  return semSinal ? `Sem sinal, usando ${dados}` : `Pronto sem sinal, ${dados}`;
}

/**
 * Uma linha diz se dá para ir ao pasto sem sinal e de quando são os dados guardados (UX-03); tocar nela
 * abre o detalhe e a atualização.
 */
export const SituacaoDoPreparo: React.FC = () => {
  const { activeTenantId, activeFarmId, isGlobalMode, applyFarmFilter } = useFarmFilter();
  const haras = useTarefasDoCampo().some((t) => t.id === 'controlar');
  const semSinal = useSemSinal();
  const preparando = usePreparando();
  const [preparo, setPreparo] = useState<CacheEntry<Preparo> | null>(null);
  const [lido, setLido] = useState(false);
  const escopo = escopoDoPreparo({ farmId: activeFarmId, isGlobalMode });

  useEffect(() => {
    if (!activeTenantId) {
      return;
    }
    let ativo = true;
    void lerPreparo(activeTenantId, escopo).then((p) => {
      if (ativo) {
        setPreparo(p);
        setLido(true);
      }
    });
    return () => {
      ativo = false;
    };
  }, [activeTenantId, escopo, preparando]);

  if (!activeTenantId || !lido) {
    return null;
  }
  const falhas = preparo?.data.falhas ?? [];
  const pronto = !!preparo && falhas.length === 0;

  return (
    <details className="campo-preparo">
      <summary>
        {preparando ? (
          <Download size={16} />
        ) : semSinal ? (
          <WifiOff size={16} />
        ) : pronto ? (
          <CheckCircle2 size={16} color="hsl(142 76% 36%)" />
        ) : (
          <AlertTriangle size={16} color="#d97706" />
        )}
        <span role="status">{resumoDoPreparo(preparo, preparando, semSinal)}</span>
        <ChevronDown size={16} aria-hidden="true" />
      </summary>
      <div>
        <p>{textoDoPreparo(preparo, preparando, semSinal)}</p>
        <p>Antes de sair da sede, confira se a linha acima diz “Pronto sem sinal”.</p>
        <p>O que você registrar sem sinal fica guardado no aparelho e é enviado sozinho depois.</p>
        {!preparando && falhas.length > 0 && (
          <>
            <strong>O que faltou</strong>
            <ul>
              {falhas.map((f) => (
                <li key={f}>{f}</li>
              ))}
            </ul>
          </>
        )}
        {!preparando && !semSinal && (
          <button
            type="button"
            className="secondary-btn"
            onClick={() =>
              void prepararAgora({
                tenantId: activeTenantId,
                farmId: activeFarmId,
                isGlobalMode,
                haras,
                applyFarmFilter,
              })
            }
          >
            Atualizar agora
          </button>
        )}
      </div>
    </details>
  );
};
