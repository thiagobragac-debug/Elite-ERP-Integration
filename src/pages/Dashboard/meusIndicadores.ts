import { alterarPreferencias } from '../../lib/preferenciasDoPerfil';

/** Grava a escolha de indicadores no perfil da pessoa. null apaga a escolha e volta ao padrão da empresa. */
export const salvarMeusIndicadores = (userId: string | null, ids: string[] | null): Promise<void> =>
  alterarPreferencias(userId, ({ selected_metrics: _anterior, ...resto }) =>
    ids ? { ...resto, selected_metrics: ids } : resto
  );
