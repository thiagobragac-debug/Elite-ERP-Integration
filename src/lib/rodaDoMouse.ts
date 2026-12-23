/**
 * Rolar a tela com o cursor sobre um `type="number"` em foco muda o valor sem a pessoa perceber.
 * Tira o foco antes: a tela rola e o número fica. Vale para os campos que ainda não usam `CampoNumero`.
 */
export function protegerNumerosDaRoda(): () => void {
  const aoRolar = (e: WheelEvent) => {
    const campo = document.activeElement;
    if (campo instanceof HTMLInputElement && campo.type === 'number' && campo === e.target) {
      campo.blur();
    }
  };
  document.addEventListener('wheel', aoRolar, { capture: true, passive: true });
  return () => document.removeEventListener('wheel', aoRolar, { capture: true });
}
