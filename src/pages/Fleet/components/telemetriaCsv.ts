export interface MaquinaTelemetria {
  id: string;
  nome: string;
  patrimonio?: string | null;
}
export interface ApontamentoTelemetria {
  maquina_id: string;
  maquinaNome: string;
  data: string;
  medidor_inicial: number;
  medidor_final: number;
}
export interface ResultadoTelemetria {
  apontamentos: ApontamentoTelemetria[];
  avisos: string[];
}

const normaliza = (s: string) =>
  s
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .trim()
    .toLowerCase();

const numero = (s: string): number => {
  const t = s.trim();
  if (!t) {
    return NaN;
  }
  // 1.250,5 (BR) ou 1250.5 (ponto decimal)
  return Number(t.includes(',') ? t.replace(/\./g, '').replace(',', '.') : t);
};

const dataISO = (s: string): string | null => {
  const t = s.trim();
  const br = /^(\d{2})\/(\d{2})\/(\d{4})$/.exec(t);
  if (br) {
    return `${br[3]}-${br[2]}-${br[1]}`;
  }
  return /^\d{4}-\d{2}-\d{2}$/.test(t) ? t : null;
};

/**
 * Lê um CSV de telemetria (colunas: maquina, data, leitura; separador ; ou ,) e transforma leituras
 * consecutivas da mesma máquina em apontamentos com medidor inicial e final (o servidor calcula o uso e
 * avança o horímetro). A primeira leitura de cada máquina é só a partida; leitura que não cresce é ignorada.
 */
export function lerTelemetriaCsv(
  texto: string,
  maquinas: MaquinaTelemetria[]
): ResultadoTelemetria {
  const avisos: string[] = [];
  const linhas = texto
    .replace(/^\uFEFF/, '')
    .split(/\r?\n/)
    .filter((l) => l.trim() !== '');
  if (linhas.length === 0) {
    return { apontamentos: [], avisos: ['Arquivo vazio.'] };
  }
  const sep =
    (linhas[0].match(/;/g)?.length ?? 0) >= (linhas[0].match(/,/g)?.length ?? 0) ? ';' : ',';
  const cab = linhas[0].split(sep).map(normaliza);
  const iMaq = cab.findIndex((c) => ['maquina', 'equipamento', 'patrimonio'].includes(c));
  const iData = cab.findIndex((c) => c === 'data');
  const iLeit = cab.findIndex((c) => ['leitura', 'horimetro', 'hodometro', 'medidor'].includes(c));
  if (iMaq < 0 || iData < 0 || iLeit < 0) {
    return { apontamentos: [], avisos: ['Cabeçalho esperado: maquina, data, leitura.'] };
  }

  const porMaquina = new Map<
    string,
    { maq: MaquinaTelemetria; pts: { data: string; leitura: number }[] }
  >();
  linhas.slice(1).forEach((linha, idx) => {
    const c = linha.split(sep);
    const ref = normaliza(c[iMaq] ?? '');
    const maq = maquinas.find(
      (m) => normaliza(m.nome) === ref || (m.patrimonio && normaliza(m.patrimonio) === ref)
    );
    const data = dataISO(c[iData] ?? '');
    const leitura = numero(c[iLeit] ?? '');
    if (!maq) {
      avisos.push(`Linha ${idx + 2}: máquina "${(c[iMaq] ?? '').trim()}" não encontrada.`);
      return;
    }
    if (!data || !(leitura >= 0)) {
      avisos.push(`Linha ${idx + 2}: data ou leitura inválida.`);
      return;
    }
    const atual = porMaquina.get(maq.id) ?? { maq, pts: [] };
    atual.pts.push({ data, leitura });
    porMaquina.set(maq.id, atual);
  });

  const apontamentos: ApontamentoTelemetria[] = [];
  porMaquina.forEach(({ maq, pts }) => {
    pts.sort((a, b) => a.data.localeCompare(b.data));
    for (let i = 1; i < pts.length; i++) {
      const ant = pts[i - 1];
      const cur = pts[i];
      if (cur.leitura <= ant.leitura) {
        avisos.push(
          `${maq.nome} em ${cur.data.split('-').reverse().join('/')}: leitura ${cur.leitura} não passa da anterior (${ant.leitura}); ignorada.`
        );
        pts[i] = ant;
        continue;
      }
      apontamentos.push({
        maquina_id: maq.id,
        maquinaNome: maq.nome,
        data: cur.data,
        medidor_inicial: ant.leitura,
        medidor_final: cur.leitura,
      });
    }
  });
  return { apontamentos, avisos };
}
