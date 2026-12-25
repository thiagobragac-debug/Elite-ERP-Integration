import { useEffect } from 'react';
import { useLocation } from 'react-router-dom';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { useMediaQuery } from '../../hooks/useMediaQuery';
import { usePermissions } from '../../hooks/usePermissions';
import { useTarefasDoCampo } from '../../hooks/useTarefasDoCampo';
import { ehPerfilDeCampo } from '../../utils/menuAcesso';
import {
  escopoDoPreparo,
  lerPreparo,
  precisaPreparar,
  prepararAgora,
  usePreparando,
} from '../../lib/preparoDoCampo';
import { usePendenciasDeEnvio } from './pendenciasContexto';

/** Deixa a tela que a pessoa abriu carregar primeiro. */
const ESPERA_INICIAL_MS = 8_000;
const CONFERIR_A_CADA_MS = 10 * 60 * 1000;

/**
 * Guarda os dados do campo sozinho, com sinal: no celular e no tablet, para quem é do campo, e em qualquer
 * aparelho em que o Modo Campo já foi aberto. O computador do escritório não baixa nada.
 */
export const PreparoAutomatico: React.FC = () => {
  const { pathname } = useLocation();
  const { activeTenantId, activeFarmId, isGlobalMode, applyFarmFilter } = useFarmFilter();
  const { can } = usePermissions();
  const haras = useTarefasDoCampo().some((t) => t.id === 'controlar');
  const { semSinal, aguardando } = usePendenciasDeEnvio();
  const preparando = usePreparando();
  const aparelhoDeToque = useMediaQuery('(pointer: coarse)');

  const podeCampo = can('bovinocultura_animais', 'read') || can('logistica', 'read');
  const noCampo = /^\/(rebanho|frota)\/campo/.test(pathname);
  const sempre = aparelhoDeToque || noCampo || ehPerfilDeCampo(can);
  // com lançamento na fila, a cópia nova apagaria da tela o que a pessoa acabou de registrar
  const liberado =
    !!activeTenantId &&
    (isGlobalMode || !!activeFarmId) &&
    podeCampo &&
    !semSinal &&
    aguardando === 0 &&
    !preparando;

  useEffect(() => {
    if (!liberado || !activeTenantId) {
      return;
    }
    let ativo = true;
    const conferir = async () => {
      const ctx = {
        tenantId: activeTenantId,
        farmId: activeFarmId,
        isGlobalMode,
        applyFarmFilter,
        haras,
      };
      const escopo = escopoDoPreparo(ctx);
      const deveCuidar = sempre || !!(await lerPreparo(activeTenantId, escopo));
      if (deveCuidar && (await precisaPreparar(activeTenantId, escopo)) && ativo) {
        void prepararAgora(ctx);
      }
    };
    const aoVoltar = () => {
      if (document.visibilityState === 'visible') {
        void conferir();
      }
    };
    const inicio = setTimeout(() => void conferir(), ESPERA_INICIAL_MS);
    const ciclo = setInterval(() => void conferir(), CONFERIR_A_CADA_MS);
    document.addEventListener('visibilitychange', aoVoltar);
    return () => {
      ativo = false;
      clearTimeout(inicio);
      clearInterval(ciclo);
      document.removeEventListener('visibilitychange', aoVoltar);
    };
  }, [liberado, sempre, activeTenantId, activeFarmId, isGlobalMode, applyFarmFilter, haras]);

  return null;
};
