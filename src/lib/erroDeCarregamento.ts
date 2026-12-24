/**
 * A tela não chegou a ser baixada (servidor fora do ar, internet caiu ou saiu uma versão nova com a aba aberta).
 * O React guarda essa falha: montar de novo o mesmo componente repete o erro. Só recarregar a página resolve.
 */
const FALHA_AO_BAIXAR =
  /failed to fetch dynamically imported module|error loading dynamically imported module|importing a module script failed|unable to preload css|loading chunk \S+ failed/i;

export function ehErroDeCarregamento(erro: unknown): boolean {
  const e = erro as { name?: string; message?: string } | null | undefined;
  return e?.name === 'ChunkLoadError' || FALHA_AO_BAIXAR.test(String(e?.message ?? ''));
}
