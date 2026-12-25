import React, { useEffect, useState } from 'react';
import { AlertTriangle, CheckCircle2, Download } from 'lucide-react';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { useSemSinal } from '../../lib/conexao';
import { fmtSalvoEm, type CacheEntry } from '../../lib/offlineCache';
import {
  escopoDoPreparo,
  lerPreparo,
  prepararAgora,
  usePreparando,
  type Preparo,
} from '../../lib/preparoDoCampo';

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

/** Diz se dá para ir ao pasto sem sinal e de quando são os dados guardados (UX-03). */
export const SituacaoDoPreparo: React.FC = () => {
  const { activeTenantId, activeFarmId, isGlobalMode, applyFarmFilter } = useFarmFilter();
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
    <div>
      <div className="campo-situacao">
        {preparando ? (
          <Download size={18} />
        ) : pronto ? (
          <CheckCircle2 size={18} color="hsl(142 76% 36%)" />
        ) : (
          <AlertTriangle size={18} color="#d97706" />
        )}
        <span role="status">{textoDoPreparo(preparo, preparando, semSinal)}</span>
        {!preparando && !semSinal && (
          <button
            type="button"
            className="secondary-btn"
            onClick={() =>
              void prepararAgora({
                tenantId: activeTenantId,
                farmId: activeFarmId,
                isGlobalMode,
                applyFarmFilter,
              })
            }
          >
            Atualizar agora
          </button>
        )}
      </div>
      {!preparando && falhas.length > 0 && (
        <details style={{ marginTop: 6, fontSize: 13 }}>
          <summary style={{ cursor: 'pointer' }}>Ver o que faltou</summary>
          <ul style={{ margin: '6px 0 0', paddingLeft: 18 }}>
            {falhas.map((f) => (
              <li key={f}>{f}</li>
            ))}
          </ul>
        </details>
      )}
    </div>
  );
};
