import React, { useMemo, useState } from 'react';
import { confirmar } from '../../lib/dialogos';
import toast from 'react-hot-toast';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { Fuel, Gauge, Timer } from 'lucide-react';
import { useNavigate, useSearchParams } from 'react-router-dom';
import { CampoNumero } from '../../components/Form/CampoNumero';
import { supabase } from '../../lib/supabase';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { formatDateBR, getTodayStr } from '../../utils/date';
import { listaComCache, chaveListaCampo } from '../../lib/listaComCache';
import { useMaquinasOpcoes } from './hooks/useFleetControls';
import { useUsageLog } from './hooks/useUsageLog';
import { useOperators } from './hooks/useOperators';
import { DefeitoCampo } from './components/DefeitoCampo';
import { LeitorCodigoBarras } from '../../components/Forms/LeitorCodigoBarras';
import { maquinaPeloCodigo } from './utils/maquinaPorCodigo';
import { deveGuardarNaFila, novoId } from './utils/filaOffline';
import { enviarAbastecimento, filaAbastecimento } from './utils/filasFrota';
import { motivoDaLeitura } from './utils/leituraMedidor';
import { useFilaPendencias } from './hooks/useFilaPendencias';
import { PendenciasAparelho } from './components/PendenciasAparelho';
import { CorrigirAbastecimentoGuardado } from './components/CorrigirAbastecimentoGuardado';
import { formatarMedidor, medidorAtual, unidadeMedidor, usaKm } from '../../utils/manutencaoFrota';
import { traduzErroEstoque } from '../../lib/estoqueErros';
import { listasFrotaCampo } from '../../lib/listasFrotaCampo';

const ATIVIDADES = ['Roçada', 'Adubação', 'Plantio', 'Transporte', 'Trato de gado', 'Manutenção'];

/** FRO-02: serviço de trato precisa dizer o lote ou o pasto (o servidor recusa sem isso). */
const exigeDestino = (a: string) => /(trato|silagem|distribui)/i.test(a);

/** O que o aparelho lembra entre um uso e outro (tanque, combustível, responsável). */
const lembrar = (k: string, v?: string) => {
  try {
    if (v !== undefined) {
      localStorage.setItem(`frota_campo_${k}`, v);
    }
    return localStorage.getItem(`frota_campo_${k}`) || '';
  } catch {
    return '';
  }
};

const grande: React.CSSProperties = {
  minHeight: 56,
  fontSize: 18,
  fontWeight: 700,
  borderRadius: 12,
  width: '100%',
};

type Modo = 'menu' | 'abastecer' | 'apontar' | 'defeito';

/** Tela de campo (FRO-21): poucos toques, botões grandes, listas guardadas para abrir sem sinal. */
export const CampoFrota: React.FC = () => {
  const { activeTenantId, activeFarmId, applyFarmFilter } = useFarmFilter();
  const queryClient = useQueryClient();
  const { motorizadas } = useMaquinasOpcoes();
  const { operadores } = useOperators();
  const { saveEntry, isSaving, opcoes, fila: filaUso } = useUsageLog();
  const navigate = useNavigate();
  // destino no formato "lote:<id>" ou "pasto:<id>", lembrado no aparelho
  const [destinoLembrado, setDestino] = useState(lembrar('destino'));
  const [modo, setModo] = useState<Modo>('menu');
  const [params] = useSearchParams();
  // QR da máquina abre esta tela já com a máquina escolhida
  const [maquina, setMaquina] = useState(params.get('maquina') || '');
  const [litros, setLitros] = useState('');
  const [leitura, setLeitura] = useState('');
  const [cheio, setCheio] = useState(false);
  const [tanqueLembrado, setTanque] = useState(lembrar('tanque'));
  const [produto, setProduto] = useState(lembrar('produto'));
  const [responsavel, setResponsavel] = useState(lembrar('responsavel'));
  const [atividade, setAtividade] = useState(ATIVIDADES[0]);
  const [horas, setHoras] = useState('');
  // veículo: hodômetro na saída e na chegada (opcional; no lugar dos quilômetros rodados)
  const [saida, setSaida] = useState('');
  const [chegada, setChegada] = useState('');
  const [corrigindoId, setCorrigindoId] = useState<string | null>(null);
  const [enviando, setEnviando] = useState(false);

  const { data: tanques = [] } = useQuery({
    queryKey: ['campo_tanques', activeTenantId, activeFarmId],
    enabled: !!activeTenantId && modo === 'abastecer',
    queryFn: async () => {
      const res = await listaComCache<{ id: string; nome: string }>(
        listasFrotaCampo.tanques.chave(activeTenantId, activeFarmId),
        () => listasFrotaCampo.tanques.buscar(activeTenantId, applyFarmFilter)
      );
      return res.data || [];
    },
  });

  // o tanque lembrado pode ser de outra fazenda: sem aparecer na lista, não vale
  const tanque = tanques.some((t) => t.id === tanqueLembrado) ? tanqueLembrado : '';

  const { data: produtos = [] } = useQuery({
    queryKey: ['campo_produtos_tanque', activeTenantId, tanque],
    enabled: !!activeTenantId && !!tanque && modo === 'abastecer',
    queryFn: async () => {
      const res = await listaComCache<any>(
        listasFrotaCampo.combustiveis.chave(activeTenantId, tanque),
        () => listasFrotaCampo.combustiveis.buscar(activeTenantId, tanque) as never
      );
      return (res.data || []).map((r: any) => ({
        id: r.produto_id as string,
        nome: (r.produtos?.nome as string) || 'Produto',
        custo: Number(r.produtos?.custo_medio) || 0,
        saldo: Number(r.quantidade) || 0,
      }));
    },
  });

  const { data: ultima } = useQuery({
    queryKey: ['campo_leitura', maquina],
    enabled: !!maquina,
    queryFn: async () => {
      const { data } = await listaComCache<any>(
        chaveListaCampo('campo_leitura', activeTenantId, maquina),
        () =>
          supabase
            .from('maquinas')
            .select('horimetro_atual, quilometragem_atual, tipo_medidor, fazenda_id, nome, status')
            .eq('id', maquina)
      );
      return data?.[0] ?? null;
    },
  });
  // sem sinal, a leitura da máquina pode não estar guardada: vale a da lista (o caminhão continua em km)
  const maq = ultima ?? motorizadas.find((m) => m.id === maquina) ?? null;
  const emKm = usaKm(maq?.tipo_medidor);
  const leituraAtual = maq ? medidorAtual(maq) : 0;
  const textoLeitura = formatarMedidor(leituraAtual, unidadeMedidor(maq));

  const fila = useFilaPendencias({
    fila: filaAbastecimento,
    tenantId: activeTenantId,
    rotulo: 'abastecimentos',
    enviar: enviarAbastecimento,
    aoEntregar: () => {
      queryClient.invalidateQueries({ queryKey: ['fuel_logs'] });
      queryClient.invalidateQueries({ queryKey: ['frota_maquinas_opcoes'] });
      queryClient.invalidateQueries({ queryKey: ['campo_leitura'] });
    },
  });

  // se só há um combustível no tanque, já vem escolhido
  const produtoEfetivo =
    produtos.length === 1 ? produtos[0].id : produtos.some((p) => p.id === produto) ? produto : '';
  // idem para o lote ou pasto lembrado: encerrado ou de outra fazenda, não vale
  const [tipoLembrado, idLembrado] = destinoLembrado.split(':');
  const destino = (tipoLembrado === 'lote' ? opcoes.lotes : opcoes.pastos).some(
    (x: any) => x.id === idLembrado
  )
    ? destinoLembrado
    : '';

  const opcoesMaquina = useMemo(() => {
    const lista = motorizadas.map((m) => ({
      id: m.id,
      rotulo: m.placa ? `${m.nome} (${m.placa})` : m.nome,
    }));
    // o QR pode abrir uma máquina de outra fazenda: ela aparece escolhida, não em branco
    return maquina && ultima?.nome && !lista.some((m) => m.id === maquina)
      ? [{ id: maquina, rotulo: ultima.nome as string }, ...lista]
      : lista;
  }, [motorizadas, maquina, ultima]);

  const abastecer = async () => {
    const l = Number(litros);
    if (!maquina || !tanque || !produtoEfetivo || !(l > 0)) {
      toast.error('Escolha a máquina, o tanque, o combustível e os litros.');
      return;
    }
    // FRO-16: sem leitura não há custo por hora, depreciação nem plano preventivo.
    if (leitura === '') {
      toast.error(`Informe a leitura do ${emKm ? 'hodômetro' : 'horímetro'}.`);
      return;
    }
    if (Number(leitura) < 0) {
      toast.error('A leitura não pode ser negativa.');
      return;
    }
    const fazenda = maq?.fazenda_id || activeFarmId;
    if (!fazenda || !activeTenantId) {
      toast.error('Não foi possível identificar a fazenda da máquina.');
      return;
    }
    const custo = produtos.find((p) => p.id === produtoEfetivo)?.custo || 0;
    const id = novoId();
    const payload: Record<string, any> = {
      id,
      tenant_id: activeTenantId,
      fazenda_id: fazenda,
      maquina_id: maquina,
      data: getTodayStr(),
      valor_medidor: Number(leitura),
      responsavel: responsavel.trim() || null,
      is_interno: true,
      fornecedor_id: null,
      numero_recibo: null,
      tanque_cheio: cheio,
      itens: [
        { produto_id: produtoEfetivo, deposito_id: tanque, quantidade: l, custo_unitario: custo },
      ],
    };
    setEnviando(true);
    try {
      const motivo = await motivoDaLeitura({
        maquinaId: maquina,
        data: payload.data,
        leitura: Number(leitura),
        maquina: maq,
      });
      if (motivo) {
        payload.leitura_motivo = motivo;
      }
      lembrar('tanque', tanque);
      lembrar('produto', produtoEfetivo);
      lembrar('responsavel', responsavel);
      let { data, error, status } = await supabase.rpc('registrar_abastecimento', { payload });
      if (error && String(error.message).includes('COMBUSTIVEL_DIVERGENTE')) {
        const aviso = String(error.message).replace(/^.*COMBUSTIVEL_DIVERGENTE:\s*/, '');
        if (!(await confirmar(aviso))) {
          return;
        }
        ({ data, error, status } = await supabase.rpc('registrar_abastecimento', {
          payload: { ...payload, confirmar_combustivel: true },
        }));
      }
      if (error) {
        if (deveGuardarNaFila(Object.assign(error, { status }))) {
          fila.guardar({
            id,
            rpc: 'registrar_abastecimento',
            payload,
            maquina_nome: maq?.nome || 'Máquina',
          });
          toast.success(
            'Sem sinal: abastecimento guardado no aparelho. Ele sobe sozinho quando o sinal voltar.'
          );
          // Sem limpar, o próximo já vinha com os litros deste e saía repetido.
          setLitros('');
          setLeitura('');
          setCheio(false);
          setModo('menu');
          return;
        }
        throw error;
      }
      if (data && (data as any).success === false) {
        throw new Error((data as any).error || 'Erro ao registrar abastecimento');
      }
      toast.success('Abastecimento registrado.');
      queryClient.invalidateQueries({ queryKey: ['fuel_logs'] });
      queryClient.invalidateQueries({ queryKey: ['campo_leitura'] });
      queryClient.invalidateQueries({ queryKey: ['frota_maquinas_opcoes'] });
      setLitros('');
      setLeitura('');
      setCheio(false);
      setModo('menu');
    } catch (err: any) {
      toast.error(`Abastecimento não registrado: ${traduzErroEstoque(err?.message)}`);
    } finally {
      setEnviando(false);
    }
  };

  // FRO-15: CNH vencida do operador cadastrado gera aviso (não bloqueia).
  const avisarCnh = (nome: string) => {
    const op = operadores.find((o) => o.nome.trim().toLowerCase() === nome.trim().toLowerCase());
    if (op?.situacao_cnh === 'VENCIDA') {
      toast(`Atenção: a CNH de ${op.nome} está vencida.`, { icon: '⚠️', duration: 8000 });
    }
  };

  const apontar = () => {
    const comMedidor = emKm && saida !== '' && chegada !== '';
    if (emKm && (saida === '') !== (chegada === '')) {
      toast.error('Informe o hodômetro na saída e na chegada, ou só os quilômetros rodados.');
      return;
    }
    if (comMedidor && !(Number(chegada) > Number(saida))) {
      toast.error('O hodômetro na chegada precisa ser maior que o da saída.');
      return;
    }
    const h = comMedidor ? Number(chegada) - Number(saida) : Number(horas);
    if (!maquina || !(h > 0)) {
      toast.error(
        `Escolha a máquina e informe ${emKm ? 'os quilômetros rodados' : 'as horas trabalhadas'}.`
      );
      return;
    }
    if (!emKm && h > 24) {
      toast.error('Um dia tem no máximo 24 horas.');
      return;
    }
    const [tipoDestino, idDestino] = destino.split(':');
    if (exigeDestino(atividade) && !idDestino) {
      toast.error('Escolha o lote ou o pasto onde o trato foi feito.');
      return;
    }
    avisarCnh(responsavel);
    lembrar('responsavel', responsavel);
    lembrar('destino', destino);
    saveEntry(
      {
        maquina_id: maquina,
        data: getTodayStr(),
        uso: h,
        medidor_inicial: comMedidor ? Number(saida) : null,
        medidor_final: comMedidor ? Number(chegada) : null,
        atividade,
        pasto_id: tipoDestino === 'pasto' ? idDestino : null,
        lote_id: tipoDestino === 'lote' ? idDestino : null,
        operador: responsavel.trim() || null,
        observacao: null,
      },
      {
        onSuccess: () => {
          setHoras('');
          setSaida('');
          setChegada('');
          setModo('menu');
        },
      }
    );
  };

  const lerQr = (codigo: string) => {
    const achada = maquinaPeloCodigo(motorizadas, codigo);
    if (achada) {
      setMaquina(achada.id);
      toast.success(`Máquina: ${achada.nome}`);
    } else {
      toast.error('Esse código não é de uma máquina motorizada desta conta.');
    }
  };

  const campoMaquina = (
    <div style={{ marginBottom: 12 }}>
      <label style={{ display: 'block' }}>
        <span className="tauze-label">Máquina</span>
        <select
          className="tauze-input"
          style={{ minHeight: 52, fontSize: 18 }}
          value={maquina}
          onChange={(e) => {
            setMaquina(e.target.value);
            // leitura e uso digitados eram da outra máquina
            setLeitura('');
            setHoras('');
            setSaida('');
            setChegada('');
          }}
        >
          <option value="">Escolha...</option>
          {opcoesMaquina.map((m) => (
            <option key={m.id} value={m.id}>
              {m.rotulo}
            </option>
          ))}
        </select>
      </label>
      {maq?.status === 'broken' && (
        <div role="alert" style={{ marginTop: 8, color: '#b91c1c', fontWeight: 700 }}>
          Esta máquina está quebrada ou foi reprovada no checklist. Não opere antes de alguém
          liberar.
        </div>
      )}
      <span style={{ display: 'block', marginTop: 8 }}>
        <LeitorCodigoBarras
          onCodigo={lerQr}
          label="Ler QR da máquina"
          title="Aponte a câmera para a etiqueta QR da máquina"
        />
      </span>
    </div>
  );

  return (
    <div style={{ maxWidth: 480, margin: '0 auto', padding: 16 }} data-testid="campo-frota">
      <datalist id="campo-operadores">
        {operadores
          .filter((o) => o.ativo)
          .map((o) => (
            <option key={o.id} value={o.nome} />
          ))}
      </datalist>
      <h2 style={{ marginTop: 0 }}>Frota no campo</h2>
      {modo === 'menu' && (
        <>
          <PendenciasAparelho
            rotulo="abastecimento(s)"
            linhas={fila.itens.map((i) => ({
              id: i.id,
              titulo: `${i.registro.maquina_nome} · abastecimento`,
              detalhe: formatDateBR(String(i.registro.payload.data)),
              guardadoEm: i.guardadoEm,
              recusado: i.situacao === 'RECUSADO',
              motivo: i.ultimoErro,
              tentativas: i.tentativas,
            }))}
            onReenviar={(id) => (id ? fila.reenviarUm(id) : fila.enviarTudo())}
            onDescartar={fila.descartar}
            onCorrigir={setCorrigindoId}
          />
          <PendenciasAparelho
            rotulo="apontamento(s)"
            linhas={filaUso.itens.map((i) => ({
              id: i.id,
              titulo: `${motorizadas.find((m) => m.id === i.registro.maquina_id)?.nome || 'Máquina'} · ${String(i.registro.atividade || '')}`,
              detalhe: formatDateBR(String(i.registro.data)),
              guardadoEm: i.guardadoEm,
              recusado: i.situacao === 'RECUSADO',
              motivo: i.ultimoErro,
              tentativas: i.tentativas,
            }))}
            onReenviar={(id) => (id ? filaUso.reenviarUm(id) : filaUso.enviarTudo())}
            onDescartar={filaUso.descartar}
            onCorrigir={() => navigate('/frota/maquina?aba=uso')}
          />
          <CorrigirAbastecimentoGuardado
            key={corrigindoId || 'nenhum'}
            item={fila.itens.find((i) => i.id === corrigindoId) || null}
            onClose={() => setCorrigindoId(null)}
            onSalvar={async (registro) => {
              fila.guardar(registro);
              await fila.reenviarUm(registro.id);
              setCorrigindoId(null);
            }}
          />
        </>
      )}
      {modo === 'menu' && (
        <div style={{ display: 'grid', gap: 12 }}>
          <button className="primary-btn" style={grande} onClick={() => setModo('abastecer')}>
            <Fuel size={22} /> Abastecer
          </button>
          <button className="primary-btn" style={grande} onClick={() => setModo('apontar')}>
            <Timer size={22} /> Apontar uso da máquina
          </button>
          <button className="glass-btn secondary" style={grande} onClick={() => setModo('defeito')}>
            Avisar defeito ou quebra
          </button>
          <a
            className="glass-btn secondary"
            style={{ ...grande, display: 'grid', placeItems: 'center' }}
            href="/frota/maquina?aba=checklist"
          >
            <Gauge size={22} /> Checklist de saída
          </a>
        </div>
      )}
      {modo === 'defeito' && (
        <div>
          {campoMaquina}
          <DefeitoCampo
            maquinaId={maquina}
            responsavel={responsavel}
            onVoltar={() => setModo('menu')}
          />
        </div>
      )}
      {modo === 'abastecer' && (
        <div>
          {campoMaquina}
          <label style={{ display: 'block', marginBottom: 12 }}>
            <span className="tauze-label">Tanque</span>
            <select
              className="tauze-input"
              style={{ minHeight: 52, fontSize: 18 }}
              value={tanque}
              onChange={(e) => setTanque(e.target.value)}
            >
              <option value="">Escolha...</option>
              {tanques.map((t) => (
                <option key={t.id} value={t.id}>
                  {t.nome}
                </option>
              ))}
            </select>
          </label>
          {produtos.length > 1 && (
            <label style={{ display: 'block', marginBottom: 12 }}>
              <span className="tauze-label">Combustível</span>
              <select
                className="tauze-input"
                style={{ minHeight: 52, fontSize: 18 }}
                value={produtoEfetivo}
                onChange={(e) => setProduto(e.target.value)}
              >
                <option value="">Escolha...</option>
                {produtos.map((p) => (
                  <option key={p.id} value={p.id}>
                    {p.nome}
                  </option>
                ))}
              </select>
            </label>
          )}
          <label style={{ display: 'block', marginBottom: 12 }}>
            <span className="tauze-label">Litros</span>
            <CampoNumero
              casas={2}
              className="tauze-input"
              style={{ minHeight: 52, fontSize: 22 }}
              min="0"
              value={litros}
              onChange={(e) => setLitros(e.target.value)}
            />
          </label>
          <label style={{ display: 'block', marginBottom: 12 }}>
            <span className="tauze-label">
              {emKm ? 'Hodômetro (km)' : 'Horímetro (h)'}
              {leituraAtual > 0 ? `, última leitura: ${textoLeitura}` : ''}
            </span>
            <CampoNumero
              casas={1}
              className="tauze-input"
              style={{ minHeight: 52, fontSize: 22 }}
              min="0"
              value={leitura}
              onChange={(e) => setLeitura(e.target.value)}
            />
          </label>
          <label style={{ display: 'block', marginBottom: 12, fontSize: 18 }}>
            <input type="checkbox" checked={cheio} onChange={(e) => setCheio(e.target.checked)} />{' '}
            Encheu o tanque?
          </label>
          <label style={{ display: 'block', marginBottom: 12 }}>
            <span className="tauze-label">Quem abasteceu</span>
            <input
              className="tauze-input"
              style={{ minHeight: 52, fontSize: 18 }}
              value={responsavel}
              onChange={(e) => setResponsavel(e.target.value)}
            />
          </label>
          <button className="primary-btn" style={grande} disabled={enviando} onClick={abastecer}>
            {enviando ? 'Salvando...' : 'Salvar'}
          </button>
          <button
            className="glass-btn secondary"
            style={{ ...grande, marginTop: 8 }}
            onClick={() => setModo('menu')}
          >
            Voltar
          </button>
        </div>
      )}
      {modo === 'apontar' && (
        <div>
          {campoMaquina}
          <span className="tauze-label">Atividade</span>
          <div style={{ display: 'flex', flexWrap: 'wrap', gap: 8, marginBottom: 12 }}>
            {ATIVIDADES.map((a) => (
              <button
                key={a}
                className={atividade === a ? 'primary-btn' : 'glass-btn secondary'}
                style={{ minHeight: 48, fontSize: 16, borderRadius: 10, padding: '0 14px' }}
                onClick={() => setAtividade(a)}
              >
                {a}
              </button>
            ))}
          </div>
          <label style={{ display: 'block', marginBottom: 12 }}>
            <span className="tauze-label">
              Onde foi feito{exigeDestino(atividade) ? '' : ' (opcional)'}
            </span>
            <select
              className="tauze-input"
              style={{ minHeight: 52, fontSize: 18 }}
              value={destino}
              onChange={(e) => setDestino(e.target.value)}
            >
              <option value="">Sem lote ou pasto</option>
              <optgroup label="Lotes">
                {opcoes.lotes.map((l: any) => (
                  <option key={l.id} value={`lote:${l.id}`}>
                    {l.nome}
                  </option>
                ))}
              </optgroup>
              <optgroup label="Pastos">
                {opcoes.pastos.map((p: any) => (
                  <option key={p.id} value={`pasto:${p.id}`}>
                    {p.nome}
                  </option>
                ))}
              </optgroup>
            </select>
          </label>
          {emKm && (
            <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 8 }}>
              {(
                [
                  ['Hodômetro na saída', saida, setSaida],
                  ['Hodômetro na chegada', chegada, setChegada],
                ] as const
              ).map(([rotulo, valor, mudar]) => (
                <label key={rotulo} style={{ display: 'block', marginBottom: 12 }}>
                  <span className="tauze-label">{rotulo}</span>
                  <CampoNumero
                    casas={1}
                    className="tauze-input"
                    style={{ minHeight: 52, fontSize: 22 }}
                    min="0"
                    placeholder={leituraAtual > 0 ? textoLeitura : ''}
                    value={valor}
                    onChange={(e) => mudar(e.target.value)}
                  />
                </label>
              ))}
            </div>
          )}
          <label style={{ display: 'block', marginBottom: 12 }}>
            <span className="tauze-label">
              {emKm ? 'Ou só os quilômetros rodados' : 'Horas trabalhadas'}
            </span>
            <CampoNumero
              casas={1}
              className="tauze-input"
              style={{ minHeight: 52, fontSize: 22 }}
              min="0"
              disabled={emKm && saida !== '' && chegada !== ''}
              value={
                emKm && saida !== '' && chegada !== ''
                  ? Math.max(Number(chegada) - Number(saida), 0)
                  : horas
              }
              onChange={(e) => setHoras(e.target.value)}
            />
          </label>
          <label style={{ display: 'block', marginBottom: 12 }}>
            <span className="tauze-label">Operador</span>
            <input
              list="campo-operadores"
              className="tauze-input"
              style={{ minHeight: 52, fontSize: 18 }}
              value={responsavel}
              onChange={(e) => setResponsavel(e.target.value)}
            />
          </label>
          <button className="primary-btn" style={grande} disabled={isSaving} onClick={apontar}>
            {isSaving ? 'Salvando...' : 'Salvar'}
          </button>
          <button
            className="glass-btn secondary"
            style={{ ...grande, marginTop: 8 }}
            onClick={() => setModo('menu')}
          >
            Voltar
          </button>
        </div>
      )}
    </div>
  );
};
