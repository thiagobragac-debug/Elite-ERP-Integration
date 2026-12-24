import { alterarPreferencias } from '../../lib/preferenciasDoPerfil';

/** Guarda quando a pessoa gerou o relatório (coluna "Última geração"). O arquivo já saiu: falha aqui não a interrompe. */
export async function registrarGeracao(
  userId: string | null | undefined,
  relatorioId: string,
  atualizarPerfil: () => Promise<unknown>
): Promise<void> {
  try {
    await alterarPreferencias(userId, (s) => ({
      ...s,
      generationHistory: {
        ...((s.generationHistory as Record<string, string> | undefined) ?? {}),
        [relatorioId]: new Date().toISOString(),
      },
    }));
    await atualizarPerfil();
  } catch (e) {
    console.error('[relatorios] histórico de geração não gravado', e);
  }
}
