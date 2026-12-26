/**
 * Fila para telas com muitos blocos: poucas consultas por vez, as mais importantes primeiro. O painel de entrada
 * pedia cerca de 25 informações no mesmo instante; o processador do banco enchia e todas demoravam juntas.
 */
export function criarFila(aoMesmoTempo: number, soltarVagaMs: number) {
  const espera: { prioridade: number; comecar: () => void }[] = [];
  let emUso = 0;

  const proxima = () => {
    while (emUso < aoMesmoTempo && espera.length > 0) {
      // a de menor número; no empate, a que chegou antes
      const i = espera.reduce((m, t, j) => (t.prioridade < espera[m].prioridade ? j : m), 0);
      emUso += 1;
      espera.splice(i, 1)[0].comecar();
    }
  };

  return <T>(prioridade: number, tarefa: () => Promise<T>): Promise<T> =>
    new Promise<T>((ok, erro) => {
      const comecar = () => {
        let ocupa = true;
        const soltar = () => {
          if (ocupa) {
            ocupa = false;
            clearTimeout(limite);
            emUso -= 1;
            proxima();
          }
        };
        // consulta presa não segura as outras: ela continua, mas a vaga é liberada
        const limite = setTimeout(soltar, soltarVagaMs);
        Promise.resolve().then(tarefa).then(ok, erro).finally(soltar);
      };
      espera.push({ prioridade, comecar });
      // espera a tela terminar de pedir tudo antes de escolher quem vai primeiro
      queueMicrotask(proxima);
    });
}

/** Fila do painel de entrada: 0 = indicadores do topo; números maiores vão depois. */
export const filaDoPainel = criarFila(3, 6_000);
