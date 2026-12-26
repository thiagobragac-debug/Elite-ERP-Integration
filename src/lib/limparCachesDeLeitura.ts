/**
 * Ao sair da conta (ou trocar de empresa), nada do que foi lido deve ficar no aparelho para o próximo usuário:
 * limpa o cache do React Query, o cache de respostas da API no service worker e as listas de uso offline.
 * NÃO apaga a fila de gravações pendentes (`offlineJobs`): são dados digitados que ainda não foram enviados.
 */
import { queryClient } from '../contexts/QueryProvider';
import { cacheLimparTudo } from './offlineCache';
import { apagarTodosOsRascunhos } from './rascunhos';
import { esquecer } from './umaVezPorDia';

export async function limparCachesDeLeitura(): Promise<void> {
  try {
    queryClient.clear();
  } catch {
    // cliente indisponível: segue limpando o resto
  }
  try {
    if (typeof caches !== 'undefined') {
      await caches.delete('supabase-api');
    }
  } catch {
    // Cache Storage indisponível (http, navegador antigo)
  }
  try {
    // quem abasteceu, tanque e destino lembrados na tela de campo são da pessoa que saiu
    Object.keys(localStorage)
      .filter((k) => k.startsWith('frota_campo_'))
      .forEach((k) => localStorage.removeItem(k));
  } catch {
    // armazenamento bloqueado
  }
  apagarTodosOsRascunhos();
  esquecer();
  await cacheLimparTudo();
}
