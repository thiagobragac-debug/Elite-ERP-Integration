import React, { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import toast from 'react-hot-toast';
import { DadosDaFicha } from '../../../components/Campo/DadosDaFicha';
import { CabecalhoDaTarefa, PeDoCampo } from '../../../components/Campo/MolduraDoCampo';
import { guardarNoCampo, lerDeHoje } from '../../../lib/campoMemoria';
import { CampoNumero } from '../../../components/Form/CampoNumero';
import { useConfirm } from '../../../contexts/ConfirmContext';
import { useOfflineJobs } from '../../../contexts/OfflineJobsContext';
import { useScale } from '../../../contexts/ScaleContext';
import { useParametrosPecuaria } from '../../../hooks/useParametrosPecuaria';
import { mudarDeLote } from '../../../lib/apartarCampo';
import { calcularPesagem } from '../../../lib/calculoPesagem';
import { lerComSinal, semSinalAgora } from '../../../lib/conexao';
import { corrigirPesagem, pesoGuardado } from '../../../lib/corrigirPesagem';
import { cacheGet, cacheSet, fmtSalvoEm } from '../../../lib/offlineCache';
import { salvarPesagens } from '../../../lib/offlineJobHandlers';
import {
  buscarAnimaisPesaveis,
  buscarAnimalPelaLeitura,
  chaveCachePesagemAnimais,
  montarLinhasPesagem,
  type EscopoPesagem,
  type WeightRow,
} from '../../../lib/pesagemCampo';
import { destinoPorFaixa, faixaValida } from '../../../utils/curral';
import { hojeBrasilia } from '../../../utils/date';
import { decimal, quantia } from '../../../utils/format';
import { localizarAnimalPorLeitura } from '../../../utils/leituraBastao';
import { GMD_MAX_PLAUSIVEL, limitesDePesagem, parsePeso } from '../../../utils/zootecnia';
import { AjustesDaPesagem, type Ajustes } from './CampoPesarAjustes';
import { ScaleConfigModal } from './ScaleConfigModal';

interface Props {
  tenantId: string;
  farmId: string | null;
  isGlobalMode: boolean;
  lotes: { id: string; nome: string }[];
  /** 1: qual animal; 2: animal aberto. Pelo endereço, o voltar do aparelho fecha o animal sem sair da tarefa. */
  etapa: number;
  onAbrir: () => void;
  onVoltar: () => void;
  onSalvo: () => void;
}

interface Lancado {
  /** O animal como estava antes desta pesagem: a correção compara com o peso anterior certo. */
  linha: WeightRow;
  peso: number;
  data: string;
  destino: 'saved' | 'queued';
  /** Lote para onde a apartação levou, ou o motivo de não ter levado. */
  lote?: string;
}

const AJUSTES_VAZIOS: Ajustes = { data: '', tipo: 'ROTINA', emJejum: false, faixas: [] };
const MAX_SUGESTOES = 6;
const MAX_AO_LADO = 40;
const MAX_LANCADOS = 4;
const kg = (v: number) => `${quantia(v)} kg`;
/** Peso da balança do jeito que o campo recebe, com uma casa. */
const pesoDaBalanca = (v: number) => String(Math.round(v * 10) / 10);
const diaDe = (iso: string | null) => (iso ? String(iso).split('T')[0] : null);
const dataBR = (iso: string) => iso.split('-').reverse().join('/');
const comSinal = (v: number) => `${v > 0 ? '+' : ''}${quantia(v)}`;
const erroDe = (e: unknown) => (e as Error)?.message || 'sem conexão';

/** Os ajustes valem para o dia de curral: sair da tela e voltar não perde as faixas de apartação. */
const chaveAjustes = (tenantId: string) => `tauze_campo_pesar_${tenantId}`;
function lerAjustes(tenantId: string): Ajustes {
  try {
    const g = JSON.parse(localStorage.getItem(chaveAjustes(tenantId)) || 'null');
    return g?.dia === hojeBrasilia() ? { ...AJUSTES_VAZIOS, ...g.ajustes } : AJUSTES_VAZIOS;
  } catch {
    return AJUSTES_VAZIOS;
  }
}

/** Pesar no curral: um animal por vez, cada peso gravado na hora. Muitos de uma vez, em Pesagens & GMD. */
export const CampoPesar: React.FC<Props> = ({
  tenantId,
  farmId,
  isGlobalMode,
  lotes,
  etapa,
  onAbrir,
  onVoltar,
  onSalvo,
}) => {
  const { confirm } = useConfirm();
  const { jobs } = useOfflineJobs();
  const { state: balanca } = useScale();
  const { pesoBoiGordo, quebraJejumPct } = useParametrosPecuaria();
  const [ajustes, setAjustes] = useState(() => lerAjustes(tenantId));
  const [ajustando, setAjustando] = useState(false);
  const [configurandoBalanca, setConfigurandoBalanca] = useState(false);
  // o lote do dia já vem escolhido quando a pessoa sai e volta
  const memoria = `pesar-lote:${tenantId}:${isGlobalMode ? 'todas' : farmId}`;
  const [loteId, setLoteId] = useState(() => lerDeHoje<string>(memoria) ?? '');
  if (loteId && lotes.length > 0 && !lotes.some((l) => l.id === loteId)) {
    setLoteId('');
  }
  const [linhas, setLinhas] = useState<WeightRow[]>([]);
  const [carregando, setCarregando] = useState(true);
  const [aviso, setAviso] = useState<string | null>(null);
  const [leitura, setLeitura] = useState('');
  const [procurando, setProcurando] = useState(false);
  const [atual, setAtual] = useState<WeightRow | null>(null);
  const [corrigindo, setCorrigindo] = useState(false);
  const [peso, setPeso] = useState('');
  const [origem, setOrigem] = useState<'MANUAL' | 'BALANCA'>('MANUAL');
  const [salvando, setSalvando] = useState(false);
  const [lancados, setLancados] = useState<Lancado[]>([]);
  const campoLeitura = useRef<HTMLInputElement>(null);
  const campoPeso = useRef<HTMLInputElement>(null);
  const buscaAtual = useRef(0);
  /** Peso da balança que já foi para um animal: não vale para o próximo. */
  const pesoUsado = useRef(balanca.stableSeq);

  const escopo: EscopoPesagem = useMemo(
    () => ({ tenantId, farmId, isGlobalMode }),
    [tenantId, farmId, isGlobalMode]
  );
  const hoje = hojeBrasilia();
  const data = ajustes.data || hoje;
  const nomeDoLote = (id?: string | null) => lotes.find((l) => l.id === id)?.nome;

  useEffect(() => {
    try {
      localStorage.setItem(
        chaveAjustes(tenantId),
        JSON.stringify({ dia: hojeBrasilia(), ajustes })
      );
    } catch {
      // sem armazenamento os ajustes valem só enquanto a tela estiver aberta
    }
  }, [ajustes, tenantId]);

  const carregar = useCallback(async () => {
    const vez = ++buscaAtual.current;
    const chave = chaveCachePesagemAnimais(escopo, loteId);
    setCarregando(true);
    setAviso(null);
    // a cópia do aparelho aparece na hora; a lista do servidor entra quando chegar
    const salvo = await cacheGet<WeightRow[]>(chave);
    if (vez !== buscaAtual.current) {
      return;
    }
    setLinhas(salvo?.data ?? []);
    try {
      const { linhas: novas } = await lerComSinal(async () =>
        montarLinhasPesagem(tenantId, await buscarAnimaisPesaveis(escopo, loteId))
      );
      if (vez === buscaAtual.current) {
        setLinhas(novas);
        void cacheSet(chave, novas);
      }
    } catch {
      if (vez === buscaAtual.current) {
        setAviso(
          salvo
            ? `Usando a lista guardada em ${fmtSalvoEm(salvo.savedAt)}.`
            : 'Sem sinal e a lista deste lote ainda não foi guardada neste aparelho.'
        );
      }
    } finally {
      if (vez === buscaAtual.current) {
        setCarregando(false);
      }
    }
  }, [escopo, loteId, tenantId]);

  useEffect(() => {
    // adiado: a carga começa trocando o estado da tela
    queueMicrotask(() => void carregar());
  }, [carregar]);

  /** Peso que o animal já tem nesta data: lançado agora, guardado no aparelho ou vindo do servidor. */
  const pesoNoDia = useCallback(
    (l: WeightRow): number | null => {
      const agora = lancados.find((x) => x.linha.animal_id === l.animal_id && x.data === data);
      return (
        agora?.peso ??
        pesoGuardado(jobs, l.animal_id, data) ??
        (diaDe(l.lastDate) === data ? l.lastWeight : null)
      );
    },
    [lancados, jobs, data]
  );
  const pesados = useMemo(
    () => linhas.filter((l) => pesoNoDia(l) !== null).length,
    [linhas, pesoNoDia]
  );

  const jaTem = atual ? pesoNoDia(atual) : null;
  const pesando = !!atual && (jaTem === null || corrigindo);

  const conta = useMemo(() => {
    if (!atual) {
      return null;
    }
    // peso anterior certo: o de antes da pesagem deste dia; sem ele, não há com o que comparar
    const antes =
      lancados.find((x) => x.linha.animal_id === atual.animal_id && x.data === data)?.linha ??
      atual;
    const base =
      corrigindo && diaDe(antes.lastDate) === data
        ? { ...antes, lastWeight: 0, lastDate: null }
        : antes;
    return calcularPesagem(
      { ...base, newWeight: peso },
      { data, hoje, emJejum: ajustes.emJejum, quebraJejumPct, pesoBoiGordo }
    );
  }, [
    atual,
    lancados,
    corrigindo,
    peso,
    data,
    hoje,
    ajustes.emJejum,
    quebraJejumPct,
    pesoBoiGordo,
  ]);

  const abrir = (l: WeightRow, corrigir = false) => {
    abriu.current = true;
    onAbrir();
    setAtual(l);
    setLeitura('');
    setCorrigindo(corrigir);
    setOrigem('MANUAL');
    const { status, stableWeight, stableSeq, currentWeight } = balanca;
    // já parado na balança e ainda não usado: o peso é deste animal
    if (
      !corrigir &&
      status === 'CONNECTED' &&
      stableWeight !== null &&
      stableWeight > 0 &&
      stableSeq !== pesoUsado.current &&
      currentWeight !== null &&
      Math.abs(currentWeight - stableWeight) < 0.5
    ) {
      pesoUsado.current = stableSeq;
      setPeso(pesoDaBalanca(stableWeight));
      setOrigem('BALANCA');
    } else {
      setPeso(corrigir ? String(pesoNoDia(l) ?? '') : '');
    }
    setTimeout(() => campoPeso.current?.focus(), 0);
  };

  const proximo = () => {
    setAtual(null);
    setCorrigindo(false);
    setPeso('');
    setLeitura('');
    setTimeout(() => campoLeitura.current?.focus(), 0);
  };

  // Voltar do aparelho: com um animal aberto, fecha o animal; sem nenhum, sai da tarefa.
  const abriu = useRef(false);
  useEffect(() => {
    if (etapa > 1 || !abriu.current) {
      return;
    }
    abriu.current = false;
    if (atual) {
      queueMicrotask(proximo);
    } else {
      onVoltar();
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps -- só quando a etapa muda
  }, [etapa]);

  // Peso estável da balança entra sozinho no animal aberto, uma vez por pesagem.
  useEffect(() => {
    if (balanca.status !== 'CONNECTED' || balanca.stableSeq === pesoUsado.current) {
      return;
    }
    if (!pesando || salvando || balanca.stableWeight === null || balanca.stableWeight <= 0) {
      return;
    }
    pesoUsado.current = balanca.stableSeq;
    const novo = pesoDaBalanca(balanca.stableWeight);
    queueMicrotask(() => {
      setPeso(novo);
      setOrigem('BALANCA');
    });
  }, [balanca.status, balanca.stableSeq, balanca.stableWeight, pesando, salvando]);

  const procurar = async () => {
    const texto = leitura.trim();
    if (!texto || procurando) {
      return;
    }
    const aqui = localizarAnimalPorLeitura(linhas, texto);
    if (aqui.tipo === 'achou') {
      abrir(linhas[aqui.indice]);
      return;
    }
    if (aqui.tipo === 'varios') {
      toast.error(`Há ${aqui.quantidade} animais com "${texto}". Toque no animal certo.`);
      return;
    }
    setProcurando(true);
    try {
      // de outro lote: primeiro a lista completa do aparelho, depois o rebanho no servidor
      const todos = (await cacheGet<WeightRow[]>(chaveCachePesagemAnimais(escopo, '')))?.data ?? [];
      const guardado = localizarAnimalPorLeitura(todos, texto);
      if (guardado.tipo === 'achou') {
        abrir(todos[guardado.indice]);
        return;
      }
      const achados = await lerComSinal(() => buscarAnimalPelaLeitura(escopo, texto));
      if (achados.length > 1) {
        toast.error('Há mais de um animal com esse brinco. Escolha a fazenda ou leia o chip.');
        return;
      }
      const { linhas: achadas } = await montarLinhasPesagem(tenantId, achados);
      if (achadas.length === 0) {
        toast.error(`Não achei o animal "${texto}". Confira o brinco.`);
        return;
      }
      abrir(achadas[0]);
    } catch {
      toast.error(`Não achei o animal "${texto}" na lista guardada neste aparelho.`);
    } finally {
      setProcurando(false);
    }
  };

  /** Apartação por faixa de peso. O peso já está gravado: se a mudança falhar, a tela diz o motivo. */
  const apartar = async (l: WeightRow, valor: number): Promise<string | undefined> => {
    const destinoId = destinoPorFaixa(valor, ajustes.faixas);
    const nome = nomeDoLote(destinoId);
    if (!destinoId || !nome || l.lote_id === destinoId) {
      return undefined;
    }
    try {
      await mudarDeLote({
        tenantId,
        animais: [{ id: l.animal_id, lote_id: l.lote_id }],
        destino: { id: destinoId, nome },
        data,
        motivo: 'Apartação por peso no Campo',
      });
      const mudar = (r: WeightRow) =>
        r.animal_id === l.animal_id ? { ...r, lote_id: destinoId } : r;
      setLinhas((p) => p.map(mudar));
      return `foi para ${nome}`;
    } catch (e) {
      toast.error(`O peso foi gravado, mas o animal não mudou de lote: ${erroDe(e)}`, {
        duration: 9000,
      });
      return `não mudou para ${nome}`;
    }
  };

  const salvar = async () => {
    if (!atual || !conta || salvando) {
      return;
    }
    const valor = parsePeso(peso);
    if (!(valor > 0)) {
      toast.error('Digite o peso.');
      return;
    }
    if (conta.dateError) {
      toast.error(`Data da pesagem inválida: ${conta.dateError}. Mude em Ajustes.`);
      return;
    }
    if (conta.outOfRange) {
      const l = limitesDePesagem(
        conta.categoria,
        conta.isTimeTravelWarning ? 0 : conta.lastWeight,
        conta.especie_id
      );
      toast.error(
        `${kg(valor)} está fora do esperado para este animal (${kg(l.min)} a ${kg(l.max)}).`
      );
      return;
    }
    if (conta.isTypoWarning) {
      const ok = await confirm({
        title: `${kg(valor)} está certo?`,
        description: `O último peso do animal ${atual.brinco} foi ${kg(conta.lastWeight)}. A diferença passa de 30% ou de ${GMD_MAX_PLAUSIVEL} kg por dia.`,
        confirmText: 'Está certo',
        cancelText: 'Corrigir',
        variant: 'danger',
      });
      if (!ok) {
        return;
      }
    }
    setSalvando(true);
    try {
      const destino = corrigindo
        ? await corrigirPesagem(jobs, {
            tenantId,
            animalId: atual.animal_id,
            brinco: atual.brinco,
            data,
            peso: valor,
          })
        : await salvarPesagens(
            [
              {
                tenant_id: tenantId,
                fazenda_id: atual.fazenda_id ?? farmId,
                animal_id: atual.animal_id,
                peso: valor,
                data_pesagem: data,
                observacao: null,
                tipo: ajustes.tipo,
                em_jejum: ajustes.emJejum,
                origem,
              },
            ],
            {
              brincos: { [atual.animal_id]: atual.brinco },
              label: `Pesagem do animal ${atual.brinco} · ${dataBR(data)}`,
              temSinal: () => !semSinalAgora(),
            }
          );
      const lote = await apartar(
        linhas.find((l) => l.animal_id === atual.animal_id) ?? atual,
        valor
      );
      setLancados((p) => {
        const antes = p.find((x) => x.linha.animal_id === atual.animal_id && x.data === data);
        return [
          { linha: antes?.linha ?? atual, peso: valor, data, destino, lote: lote ?? antes?.lote },
          ...p.filter((x) => x !== antes),
        ];
      });
      onSalvo();
      proximo();
    } catch (e) {
      toast.error(`O peso não foi gravado: ${erroDe(e)}`, { duration: 9000 });
    } finally {
      setSalvando(false);
    }
  };

  if (ajustando) {
    return (
      <AjustesDaPesagem
        valor={ajustes}
        hoje={hoje}
        lotes={lotes}
        balancaLigada={balanca.status === 'CONNECTED'}
        onChange={setAjustes}
        onBalanca={() => setConfigurandoBalanca(true)}
        onPronto={() => setAjustando(false)}
      >
        <ScaleConfigModal
          isOpen={configurandoBalanca}
          onClose={() => setConfigurandoBalanca(false)}
        />
      </AjustesDaPesagem>
    );
  }

  const sugestoes =
    !atual && leitura.trim()
      ? linhas
          .filter((l) => l.brinco.toLowerCase().includes(leitura.trim().toLowerCase()))
          .slice(0, MAX_SUGESTOES)
      : [];
  // tela larga: quem falta fica ao lado, e o que se digita filtra a lista
  const procurado = atual ? '' : leitura.trim().toLowerCase();
  const faltam = linhas.filter(
    (l) =>
      pesoNoDia(l) === null &&
      l.animal_id !== atual?.animal_id &&
      l.brinco.toLowerCase().includes(procurado)
  );
  const valeConta = !!conta && parsePeso(peso) > 0;
  const temGanho = valeConta && conta.lastWeight > 0 && !conta.isTimeTravelWarning;
  const tom = temGanho && conta.evolucao < 0 ? 'atencao' : 'bom';
  const faixasAtivas = ajustes.faixas.filter(faixaValida).length;
  const resumoAjustes = [
    data === hoje ? 'Hoje' : dataBR(data),
    ajustes.emJejum ? 'em jejum' : 'sem jejum',
    faixasAtivas > 0 ? 'com apartação' : 'sem apartação',
  ].join(', ');

  return (
    <>
      <CabecalhoDaTarefa titulo="Pesar" onVoltar={atual ? proximo : onVoltar}>
        {carregando && linhas.length === 0
          ? 'Carregando animais…'
          : `${loteId ? `${nomeDoLote(loteId) ?? 'Lote'}, ` : ''}${pesados} de ${linhas.length} pesados`}
      </CabecalhoDaTarefa>
      <form
        className="campo-form campo-painel"
        data-escolha={!atual || undefined}
        onSubmit={(e) => {
          e.preventDefault();
          void (atual ? (pesando ? salvar() : proximo()) : procurar());
        }}
      >
        {!atual && (
          <>
            <div className="campo-ficha">
              <label>
                Lote
                <select
                  className="tauze-input"
                  value={loteId}
                  onChange={(e) => {
                    setLoteId(e.target.value);
                    guardarNoCampo(memoria, e.target.value);
                  }}
                >
                  <option value="">Todos os lotes</option>
                  {lotes.map((l) => (
                    <option key={l.id} value={l.id}>
                      {l.nome}
                    </option>
                  ))}
                </select>
              </label>
              <label>
                Brinco ou chip
                <input
                  ref={campoLeitura}
                  className="tauze-input"
                  inputMode="search"
                  autoComplete="off"
                  autoFocus
                  placeholder="Digite o brinco ou leia o chip"
                  value={leitura}
                  onChange={(e) => setLeitura(e.target.value)}
                />
              </label>
              {aviso && (
                <p role="status" className="campo-aviso" data-atencao>
                  {aviso}
                </p>
              )}
              {sugestoes.length > 0 && (
                <ul className="campo-animais campo-sugestoes">
                  {sugestoes.map((l) => (
                    <li key={l.animal_id}>
                      <button type="button" onClick={() => abrir(l)}>
                        Brinco {l.brinco}
                        <small>
                          {pesoNoDia(l) !== null
                            ? 'já pesado'
                            : l.lastWeight > 0 && kg(l.lastWeight)}
                        </small>
                      </button>
                    </li>
                  ))}
                </ul>
              )}
            </div>
            {linhas.length > 0 && (
              <aside className="campo-lado campo-so-largo" aria-label="Animais que faltam pesar">
                <h2 className="campo-pergunta">
                  {faltam.length === 0
                    ? 'Nenhum animal por pesar aqui'
                    : `Por pesar: ${faltam.length.toLocaleString('pt-BR')}`}
                </h2>
                <ul className="campo-animais">
                  {faltam.slice(0, MAX_AO_LADO).map((l) => (
                    <li key={l.animal_id}>
                      <button type="button" onClick={() => abrir(l)}>
                        {l.brinco}
                        <small>{l.lastWeight > 0 ? kg(l.lastWeight) : 'primeira pesagem'}</small>
                      </button>
                    </li>
                  ))}
                </ul>
                {faltam.length > MAX_AO_LADO && (
                  <p className="campo-aviso">Digite o brinco para achar os outros.</p>
                )}
              </aside>
            )}
          </>
        )}
        {atual && (
          <>
            <div className="campo-ficha">
              <div className="campo-animal">
                <div>
                  Brinco {atual.brinco}
                  <small>
                    {[
                      [atual.raca, atual.sexo === 'M' ? 'macho' : atual.sexo === 'F' ? 'fêmea' : '']
                        .filter(Boolean)
                        .join(', '),
                      loteId && atual.lote_id !== loteId
                        ? `é do lote ${nomeDoLote(atual.lote_id) ?? 'sem nome aqui'}`
                        : '',
                    ]
                      .filter(Boolean)
                      .join(' · ')}
                    <span className="campo-so-celular">
                      {atual.lastWeight > 0
                        ? ` · último ${kg(atual.lastWeight)}${atual.lastDate ? ` em ${dataBR(diaDe(atual.lastDate) as string)}` : ''}`
                        : ' · primeira pesagem'}
                    </span>
                  </small>
                </div>
                <button type="button" className="campo-link" onClick={proximo}>
                  Trocar
                </button>
              </div>
              <DadosDaFicha
                dados={[
                  {
                    nome: 'Último peso',
                    valor: atual.lastWeight > 0 ? kg(atual.lastWeight) : 'primeira pesagem',
                  },
                  !!atual.lastDate && {
                    nome: 'Pesado em',
                    valor: dataBR(diaDe(atual.lastDate) as string),
                  },
                  pesando &&
                    atual.lastWeight > 0 && {
                      nome: 'Ganho',
                      valor: temGanho ? `${comSinal(conta.evolucao)} kg` : '—',
                      tom: temGanho ? tom : undefined,
                    },
                  pesando &&
                    atual.lastWeight > 0 && {
                      nome: conta?.gmdAjustado ? 'Por dia, ajustado pelo jejum' : 'Por dia',
                      valor: temGanho && conta.hasGmd ? `${decimal(conta.gmd, 2)} kg` : '—',
                      tom: temGanho && conta.hasGmd ? tom : undefined,
                    },
                ]}
              />
            </div>
            <div className="campo-acao" data-numero>
              {pesando ? (
                <>
                  <label>
                    Peso (kg)
                    <CampoNumero
                      ref={campoPeso}
                      casas={1}
                      className="tauze-input campo-peso"
                      value={peso}
                      onChange={(e) => {
                        setPeso(e.target.value);
                        setOrigem('MANUAL');
                      }}
                    />
                  </label>
                  <p className="campo-ganho" data-na-ficha={temGanho || undefined} role="status">
                    {temGanho
                      ? `${comSinal(conta.evolucao)} kg${conta.hasGmd ? `, ${decimal(conta.gmd, 2)} kg por dia` : ''}${conta.gmdAjustado ? ' (ajustado pelo jejum)' : ''}`
                      : balanca.status === 'CONNECTED' && !valeConta
                        ? balanca.currentWeight !== null
                          ? `Balança: ${quantia(balanca.currentWeight, 1)} kg, esperando parar`
                          : 'Balança ligada, esperando o peso'
                        : ''}
                  </p>
                </>
              ) : (
                <div className="campo-linha">
                  <div>
                    Já pesado em {dataBR(data)}: <strong>{kg(jaTem as number)}</strong>
                  </div>
                  <button type="button" className="campo-link" onClick={() => abrir(atual, true)}>
                    Corrigir
                  </button>
                </div>
              )}
            </div>
          </>
        )}
        <div className="campo-rodape">
          {!corrigindo &&
            lancados.slice(0, MAX_LANCADOS).map((x, i) => (
              // no celular só o último aparece; na tela larga, os anteriores vêm ao lado
              <div
                key={`${x.linha.animal_id}:${x.data}`}
                className="campo-linha"
                data-anterior={i > 0 || undefined}
                role={i === 0 ? 'status' : undefined}
              >
                <div>
                  {i === 0 ? 'Último lançado: brinco' : 'Brinco'} {x.linha.brinco},{' '}
                  <strong>{kg(x.peso)}</strong>
                  <small>
                    {[x.destino === 'queued' ? 'guardado no aparelho' : 'gravado', x.lote]
                      .filter(Boolean)
                      .join(', ')}
                  </small>
                </div>
                {/* com um peso digitado, tocar aqui sem querer o perderia */}
                {x.data === data && x.linha.animal_id !== atual?.animal_id && (
                  <button
                    type="button"
                    className="campo-link"
                    disabled={salvando || (pesando && peso !== '')}
                    onClick={() => abrir(x.linha, true)}
                  >
                    Corrigir
                  </button>
                )}
              </div>
            ))}
          <div className="campo-linha campo-ajustes">
            <div>{resumoAjustes}</div>
            <button type="button" className="campo-link" onClick={() => setAjustando(true)}>
              Ajustes
            </button>
          </div>
        </div>
        <PeDoCampo>
          <button type="submit" className="primary-btn" disabled={salvando || procurando}>
            {salvando
              ? 'Salvando…'
              : procurando
                ? 'Procurando…'
                : !atual
                  ? 'Continuar'
                  : !pesando
                    ? 'Próximo animal'
                    : corrigindo
                      ? 'Salvar correção'
                      : 'Salvar e próximo'}
          </button>
        </PeDoCampo>
      </form>
    </>
  );
};
