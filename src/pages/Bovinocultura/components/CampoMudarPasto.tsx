import React, { useEffect, useMemo, useState } from 'react';
import { ChevronRight } from 'lucide-react';
import toast from 'react-hot-toast';
import { CampoNumero } from '../../../components/Form/CampoNumero';
import { DadosDaFicha } from '../../../components/Campo/DadosDaFicha';
import { MaisDados } from '../../../components/Campo/MaisDados';
import { nomeDoDia } from '../../../lib/campoMemoria';
import { PeDoCampo } from '../../../components/Campo/MolduraDoCampo';
import { uaFromPeso } from '../../../constants/especies';
import {
  MOTIVOS_REMANEJAMENTO,
  PASTURE_STATUS,
  PASTURE_STATUS_LABEL,
  capacidadeTotalUA,
  carenciaDoPasto,
  normalizePastureStatus,
} from '../../../constants/livestock';
import { useParametrosPecuaria } from '../../../hooks/useParametrosPecuaria';
import { concordar } from '../../../lib/concordar';
import { listaComCache } from '../../../lib/listaComCache';
import { CHAVES_CAMPO } from '../../../lib/modoCampo';
import { loteInteiroNoPasto, mudarDePasto } from '../../../lib/moverPastoCampo';
import { novaChave } from '../../../lib/offlineJobHandlers';
import { supabase } from '../../../lib/supabase';
import { hojeBrasilia } from '../../../utils/date';
import { DiaDoServico } from '../../Fleet/components/DiaDoServico';
import { CampoEscolha } from './CampoEscolha';

interface AnimalNoPasto {
  id: string;
  brinco?: string;
  lote_id?: string | null;
  pasto_id?: string | null;
  peso_atual?: number | null;
  categoria?: string | null;
  especie_id?: string | null;
}

interface Pasto {
  id: string;
  nome: string;
  status?: string | null;
  fazenda_id?: string | null;
  area?: unknown;
  capacidade_ua?: unknown;
  data_ultima_fertilizacao?: unknown;
  carencia_ate?: unknown;
  adubacao_carencia_dias?: unknown;
}

interface Props<A extends AnimalNoPasto> {
  tenantId: string;
  escopo: string | null | undefined;
  applyFarmFilter: (query: any) => any;
  /** Animais vivos, já com as trocas guardadas neste aparelho. */
  animais: A[];
  lotes: { id: string; nome: string; pasto_id?: string | null }[];
  carregando: boolean;
  aviso: string | null;
  semSinal: boolean;
  /** 1: de onde saem; 2: para onde vão; 3: quem vai e confirmar; 4: escolher animais. */
  etapa: number;
  onEtapa: (n: number) => void;
  onVoltar: () => void;
  onFeito: () => void;
}

const TODOS = 'todos';
const ESCOLHER = 'escolher';
const nomes = new Intl.Collator('pt-BR', { numeric: true });
const cabecas = (n: number) => concordar(`${n.toLocaleString('pt-BR')} cabeça(s)`);
const ua = (v: number) => v.toLocaleString('pt-BR', { maximumFractionDigits: 1 });

/** Mudar de pasto em três toques: de onde saem, para onde vão, confirmar. Funciona sem sinal. */
export function CampoMudarPasto<A extends AnimalNoPasto>({
  tenantId,
  escopo,
  applyFarmFilter,
  animais,
  lotes,
  carregando,
  aviso,
  semSinal,
  etapa,
  onEtapa,
  onVoltar,
  onFeito,
}: Props<A>) {
  const { carenciaAdubacaoDias } = useParametrosPecuaria();
  const [chave] = useState(() => `mover-pasto:${novaChave()}`);
  const [pastos, setPastos] = useState<Pasto[] | null>(null);
  const [origemId, setOrigemId] = useState('');
  const [destinoId, setDestinoId] = useState('');
  const [quem, setQuem] = useState(TODOS);
  const [marcados, setMarcados] = useState<A[]>([]);
  const [busca, setBusca] = useState('');
  const [motivo, setMotivo] = useState<string>(MOTIVOS_REMANEJAMENTO[0]);
  const [data, setData] = useState(hojeBrasilia());
  const [alturaSaida, setAlturaSaida] = useState('');
  const [alturaEntrada, setAlturaEntrada] = useState('');
  const [descansar, setDescansar] = useState(true);
  const [salvando, setSalvando] = useState(false);

  useEffect(() => {
    let vale = true;
    void listaComCache<Pasto>(CHAVES_CAMPO.pastos(tenantId, escopo), () =>
      applyFarmFilter(
        supabase
          .from('pastos')
          .select('*')
          .eq('tenant_id', tenantId)
          .is('deleted_at', null)
          .order('nome')
      )
    ).then((r) => vale && setPastos(r.data ?? []));
    return () => {
      vale = false;
    };
  }, [tenantId, escopo, applyFarmFilter, semSinal]);

  const porPasto = useMemo(() => {
    const m = new Map<string, A[]>();
    animais.forEach((a) => a.pasto_id && m.set(a.pasto_id, [...(m.get(a.pasto_id) ?? []), a]));
    return m;
  }, [animais]);

  const lista = pastos ?? [];
  const origem = lista.find((p) => p.id === origemId);
  const destino = lista.find((p) => p.id === destinoId);
  const doPasto = porPasto.get(origemId) ?? [];

  const bloqueio = (p: Pasto): string | null => {
    if (normalizePastureStatus(p.status ?? '') === PASTURE_STATUS.RENOVATION) {
      return 'em reforma';
    }
    const c = carenciaDoPasto(p, new Date(), carenciaAdubacaoDias);
    return c.ativa && c.ate ? `em carência até ${c.ate.toLocaleDateString('pt-BR')}` : null;
  };

  const passo = !origem ? 1 : !destino ? Math.min(etapa, 2) : etapa;

  if (passo === 1) {
    const comGado = lista
      .filter((p) => porPasto.has(p.id))
      .sort((a, b) => nomes.compare(a.nome, b.nome));
    let texto = aviso;
    if (carregando || !pastos) {
      texto = 'Carregando os pastos…';
    } else if (comGado.length === 0) {
      texto = aviso ?? 'Nenhum pasto com animais.';
    }
    return (
      <div className="campo-form campo-painel" data-escolha>
        <div className="campo-ficha">
          <h2 className="campo-pergunta">De qual pasto eles saem?</h2>
          {texto && <p className="campo-aviso">{texto}</p>}
        </div>
        <div className="campo-lado">
          <ul className="campo-animais">
            {comGado.map((p) => (
              <li key={p.id}>
                <button
                  type="button"
                  onClick={() => {
                    if (p.id !== origemId) {
                      setQuem(TODOS);
                      setMarcados([]);
                      setBusca('');
                    }
                    setOrigemId(p.id);
                    onEtapa(2);
                  }}
                >
                  {p.nome}
                  <small>{cabecas(porPasto.get(p.id)!.length)}</small>
                  <ChevronRight size={18} aria-hidden="true" />
                </button>
              </li>
            ))}
          </ul>
        </div>
      </div>
    );
  }

  if (passo === 2) {
    // de uma fazenda para outra vai com GTA, pela tela Pastos
    const outros = lista
      .filter((p) => p.id !== origemId && p.fazenda_id === origem!.fazenda_id)
      .sort((a, b) => nomes.compare(a.nome, b.nome));
    return (
      <div className="campo-form campo-painel" data-escolha>
        <div className="campo-ficha">
          <h2 className="campo-pergunta">Saem de {origem!.nome}. Para qual pasto vão?</h2>
          {outros.length === 0 && (
            <p className="campo-aviso">Esta fazenda não tem outro pasto cadastrado.</p>
          )}
          <DadosDaFicha dados={[{ nome: 'Animais no pasto', valor: cabecas(doPasto.length) }]} />
        </div>
        <div className="campo-lado">
          <ul className="campo-animais">
            {outros.map((p) => {
              const motivoBloqueio = bloqueio(p);
              const n = porPasto.get(p.id)?.length ?? 0;
              const situacao = PASTURE_STATUS_LABEL[normalizePastureStatus(p.status ?? '')];
              return (
                <li key={p.id}>
                  <button
                    type="button"
                    disabled={!!motivoBloqueio}
                    onClick={() => {
                      setDestinoId(p.id);
                      onEtapa(3);
                    }}
                  >
                    {p.nome}
                    <small>
                      {motivoBloqueio ?? (n > 0 ? cabecas(n) : `vazio, ${situacao.toLowerCase()}`)}
                    </small>
                    <ChevronRight size={18} aria-hidden="true" />
                  </button>
                </li>
              );
            })}
          </ul>
        </div>
      </div>
    );
  }

  if (passo === 4) {
    const t = busca.trim().toLowerCase();
    const achados = t
      ? doPasto.filter((a) =>
          String(a.brinco ?? '')
            .toLowerCase()
            .includes(t)
        )
      : doPasto;
    const alternar = (a: A) =>
      setMarcados((p) =>
        p.some((x) => x.id === a.id) ? p.filter((x) => x.id !== a.id) : [...p, a]
      );
    return (
      <CampoEscolha
        pergunta={`Quais animais saem de ${origem!.nome}?`}
        varios
        animais={achados}
        escolhidos={marcados}
        lotes={[]}
        loteId=""
        busca={busca}
        carregando={carregando}
        aviso={aviso}
        onLote={() => undefined}
        onBusca={setBusca}
        onLeitura={() => {
          const exato = doPasto.find((a) => String(a.brinco ?? '').toLowerCase() === t);
          if (exato) {
            if (!marcados.some((x) => x.id === exato.id)) {
              alternar(exato);
            }
            setBusca('');
          }
        }}
        onEscolher={alternar}
        onEscolhidos={setMarcados}
        onContinuar={onVoltar}
      />
    );
  }

  const lotesDoPasto = lotes
    .map((l) => ({ ...l, n: doPasto.filter((a) => a.lote_id === l.id).length }))
    .filter((l) => l.n > 0);
  let vao = doPasto;
  if (quem === ESCOLHER) {
    vao = marcados;
  } else if (quem !== TODOS) {
    vao = doPasto.filter((a) => a.lote_id === quem);
  }
  const somaUa = (l: A[]) =>
    l.reduce((s, a) => s + uaFromPeso(a.peso_atual, a.categoria, a.especie_id), 0);
  const capacidade = capacidadeTotalUA(destino!.area, destino!.capacidade_ua);
  const ficaCom = somaUa(porPasto.get(destinoId) ?? []) + somaUa(vao);
  const emDescanso = normalizePastureStatus(destino!.status ?? '') === PASTURE_STATUS.RESTING;

  const origemEsvazia =
    vao.length === doPasto.length &&
    normalizePastureStatus(origem!.status ?? '') !== PASTURE_STATUS.RESTING;

  const salvar = async () => {
    if (vao.length === 0) {
      toast.error('Escolha os animais.');
      return;
    }
    if (!data || data > hojeBrasilia()) {
      toast.error('A data não pode ser futura.');
      return;
    }
    if ([alturaSaida, alturaEntrada].some((x) => x !== '' && !(Number(x) > 0))) {
      toast.error('A altura do capim precisa ser maior que zero.');
      return;
    }
    setSalvando(true);
    try {
      const r = await mudarDePasto({
        chave,
        tenantId,
        animalIds: vao.map((a) => a.id),
        lote: loteInteiroNoPasto(vao, doPasto, lotes, origemId),
        origem: origemId,
        destino: { id: destinoId, nome: destino!.nome },
        data,
        motivo,
        alturaSaidaCm: Number(alturaSaida) > 0 ? Number(alturaSaida) : null,
        alturaEntradaCm: Number(alturaEntrada) > 0 ? Number(alturaEntrada) : null,
        origemDescanso: origemEsvazia && descansar,
      });
      toast.success(
        r === 'queued'
          ? 'Guardado neste aparelho: será enviado quando houver sinal.'
          : concordar(`${vao.length} animal(is) em ${destino!.nome}.`)
      );
      onFeito();
    } catch (e: any) {
      toast.error(e?.message ?? 'Não foi possível mudar de pasto.', { duration: 9000 });
    } finally {
      setSalvando(false);
    }
  };

  return (
    <form
      className="campo-form campo-painel"
      onSubmit={(e) => {
        e.preventDefault();
        void salvar();
      }}
    >
      <div className="campo-ficha">
        <p className="campo-resumo">
          De <strong>{origem!.nome}</strong> para <strong>{destino!.nome}</strong>
        </p>
        <DadosDaFicha
          dados={[
            { nome: 'Vão', valor: cabecas(vao.length) },
            {
              nome: `Já em ${destino!.nome}`,
              valor: cabecas(porPasto.get(destinoId)?.length ?? 0),
            },
            {
              nome: 'Fica com',
              valor: `${ua(ficaCom)} UA`,
              tom: capacidade > 0 && ficaCom > capacidade ? 'atencao' : undefined,
            },
            capacidade > 0 && { nome: 'Comporta', valor: `${ua(capacidade)} UA` },
          ]}
        />
      </div>
      <div className="campo-acao">
        <label>
          Quem vai?
          <select
            className="tauze-input"
            value={quem}
            onChange={(e) => {
              setQuem(e.target.value);
              if (e.target.value === ESCOLHER) {
                onEtapa(4);
              }
            }}
          >
            <option value={TODOS}>Todos ({doPasto.length.toLocaleString('pt-BR')})</option>
            {lotesDoPasto.length > 1 &&
              lotesDoPasto.map((l) => (
                <option key={l.id} value={l.id}>
                  Lote {l.nome} ({l.n.toLocaleString('pt-BR')})
                </option>
              ))}
            <option value={ESCOLHER}>Escolher animais</option>
          </select>
        </label>
        {quem === ESCOLHER && (
          <button type="button" className="campo-link" onClick={() => onEtapa(4)}>
            {concordar(`${marcados.length} animal(is) escolhido(s)`)}: mudar a escolha
          </button>
        )}
        {emDescanso && (
          <p className="campo-aviso" data-atencao>
            {destino!.nome} está em descanso.
          </p>
        )}
        {capacidade > 0 && ficaCom > capacidade && (
          <p className="campo-aviso" data-atencao>
            Vai passar da capacidade: {destino!.nome} fica com {ua(ficaCom)} UA e comporta{' '}
            {ua(capacidade)}.
          </p>
        )}
        <MaisDados
          resumo={[
            nomeDoDia(data),
            motivo,
            origemEsvazia && `${origem!.nome} ${descansar ? 'fica em descanso' : 'sem descanso'}`,
          ]
            .filter(Boolean)
            .join(', ')}
        >
          <DiaDoServico valor={data} onChange={setData} />
          <label>
            Motivo
            <select
              className="tauze-input"
              value={motivo}
              onChange={(e) => setMotivo(e.target.value)}
            >
              {MOTIVOS_REMANEJAMENTO.filter((m) => m !== 'Transferência entre Fazendas').map(
                (m) => (
                  <option key={m}>{m}</option>
                )
              )}
            </select>
          </label>
          {origemEsvazia && (
            <label className="campo-marcar">
              <input
                type="checkbox"
                checked={descansar}
                onChange={(e) => setDescansar(e.target.checked)}
              />
              Deixar {origem!.nome} em descanso
            </label>
          )}
          <div className="campo-dois">
            <label>
              Capim na saída (cm)
              <CampoNumero
                casas={1}
                className="tauze-input"
                value={alturaSaida}
                onChange={(e) => setAlturaSaida(e.target.value)}
              />
            </label>
            <label>
              Capim na entrada (cm)
              <CampoNumero
                casas={1}
                className="tauze-input"
                value={alturaEntrada}
                onChange={(e) => setAlturaEntrada(e.target.value)}
              />
            </label>
          </div>
        </MaisDados>
      </div>
      <PeDoCampo>
        <button type="submit" className="primary-btn" disabled={salvando || vao.length === 0}>
          {salvando ? 'Salvando…' : concordar(`Mudar ${vao.length} animal(is)`)}
        </button>
      </PeDoCampo>
    </form>
  );
}
