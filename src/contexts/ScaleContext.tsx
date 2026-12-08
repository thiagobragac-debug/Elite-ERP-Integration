import React, {
  createContext,
  useContext,
  useReducer,
  useRef,
  useCallback,
  useEffect,
} from 'react';
import toast from 'react-hot-toast';

// ─── Types ────────────────────────────────────────────────────────────────────

export type ScaleBrand = 'TRUTEST' | 'GALLAGHER' | 'COIMMA' | 'DIGISTAR' | 'OUTRO';
export type ScaleConnectionType = 'BLUETOOTH' | 'USB';
export type ScaleStatus = 'IDLE' | 'CONNECTING' | 'CONNECTED' | 'ERROR';

export interface ScaleState {
  status: ScaleStatus;
  brand: ScaleBrand;
  connectionType: ScaleConnectionType;
  deviceName: string | null;
  /** Última leitura recebida (instantânea, oscila com o animal se mexendo). */
  currentWeight: number | null;
  /** Último peso ESTÁVEL (leituras consecutivas iguais). Use este para gravar pesagem. */
  stableWeight: number | null;
  /** Incrementa a cada novo peso estável — consumidores reagem a ele, não ao foco/render. */
  stableSeq: number;
  rawLog: string[];
  errorMessage: string | null;
}

type ScaleAction =
  | { type: 'SET_STATUS'; payload: ScaleStatus }
  | { type: 'SET_BRAND'; payload: ScaleBrand }
  | { type: 'SET_CONNECTION_TYPE'; payload: ScaleConnectionType }
  | { type: 'SET_DEVICE_NAME'; payload: string | null }
  | { type: 'EMIT_WEIGHT'; payload: number }
  | { type: 'EMIT_STABLE'; payload: number }
  | { type: 'ADD_LOG'; payload: string }
  | { type: 'SET_ERROR'; payload: string }
  | { type: 'DISCONNECT' };

// ─── GATT Constants ───────────────────────────────────────────────────────────
//
// Nordic UART Service (NUS) — used by Tru-Test S3, S5, XRS2, EziWeigh7
//   Service:        6e400001-b5a3-f393-e0a9-e50e24dcca9e
//   TX (write to):  6e400002-b5a3-f393-e0a9-e50e24dcca9e
//   RX (notify):    6e400003-b5a3-f393-e0a9-e50e24dcca9e  ← we subscribe here
//
// Gallagher FFE0 — used by Gallagher W20, W30
//   Service:        0000ffe0-0000-1000-8000-00805f9b34fb
//   Char (notify):  0000ffe1-0000-1000-8000-00805f9b34fb

const NORDIC_UART_SERVICE = '6e400001-b5a3-f393-e0a9-e50e24dcca9e';
const NORDIC_UART_TX_CHAR = '6e400002-b5a3-f393-e0a9-e50e24dcca9e'; // write
const NORDIC_UART_RX_CHAR = '6e400003-b5a3-f393-e0a9-e50e24dcca9e'; // notify (scale → browser)
const GALLAGHER_SERVICE = '0000ffe0-0000-1000-8000-00805f9b34fb';
const GALLAGHER_CHAR = '0000ffe1-0000-1000-8000-00805f9b34fb';

// All service UUIDs we ever request — must be declared as optionalServices
// in EVERY filter entry so Chrome grants access, regardless of brand chosen.
const ALL_SERVICES = [NORDIC_UART_SERVICE, GALLAGHER_SERVICE];

// Device name prefixes by brand.
// Using 'acceptAllDevices' for brands where the BT name is highly variable,
// but always restricting with optionalServices to limit what Chrome exposes.
const BRAND_BT_OPTIONS: Record<ScaleBrand, RequestDeviceOptions> = {
  TRUTEST: {
    // Tru-Test advertises as: "TRU-TEST S3-XXXX", "EziWeigh7 XXXXXXXX",
    // "XRS2 XXXXXXXX", "TW-3 XXXXXXXX", "TW-5 XXXXXXXX", "EID XXXXXXXX"
    filters: [
      { namePrefix: 'TRU-TEST' },
      { namePrefix: 'EziWeigh' },
      { namePrefix: 'XRS2' },
      { namePrefix: 'S3-' },
      { namePrefix: 'S5-' },
      { namePrefix: 'TW-3' },
      { namePrefix: 'TW-5' },
      { namePrefix: 'EID' },
    ],
    optionalServices: ALL_SERVICES, // declare both so fallback service is accessible
  },
  GALLAGHER: {
    // Gallagher W20/W30 advertise as "W20-XXXXXXXX" or "Gallagher W20"
    filters: [
      { namePrefix: 'W20' },
      { namePrefix: 'W30' },
      { namePrefix: 'Gallagher' },
      { namePrefix: 'GAL-' },
    ],
    optionalServices: ALL_SERVICES,
  },
  COIMMA: {
    // Coimma uses BLE modules with generic names — allow all but restrict services
    acceptAllDevices: true,
    optionalServices: ALL_SERVICES,
  },
  DIGISTAR: {
    // Digistar BLE models advertise as "DST-XXXX" or "Digistar XXXX"
    filters: [{ namePrefix: 'DST-' }, { namePrefix: 'Digistar' }],
    optionalServices: ALL_SERVICES,
  },
  OUTRO: {
    // Unknown brand — show all devices, try every known service
    acceptAllDevices: true,
    optionalServices: ALL_SERVICES,
  },
};

// ─── Weight Parser ────────────────────────────────────────────────────────────
//
// Formats handled per brand:
//
//  TRUTEST  │ "RW,0342.7,KG\r\n"   (new firmware, comma-separated)
//           │ "WI,0342.7,KG\r\n"   (alternate command)
//           │ "RW0342.7KG\r\n"     (old firmware, no separator)
//           │ "\x02RW0342.7KG\x03" (STX/ETX framing, control chars stripped)
//
//  GALLAGHER│ "$W,342.7,kg\r\n"    (standard Gallagher W20/W30)
//
//  COIMMA   │ "WT:342.7KG\r\n"     (Coimma protocol)
//           │ "342.7\r\n"          (raw numeric fallback)
//
//  DIGISTAR │ "P:342.7\r\n"        (Digistar standard)
//           │ "342.7\r\n"          (raw numeric fallback)
//
//  OUTRO    │ Any 2-4 digit number with optional decimal

export function parseWeightString(raw: string, brand: ScaleBrand): number | null {
  // Strip control bytes (STX, ETX, CR, LF, NUL, etc.) — keep printable ASCII
  // eslint-disable-next-line no-control-regex -- intencional: remove bytes de controle (STX/ETX/CR/LF/NUL) vindos da balança
  const s = raw.replace(/[\x00-\x1F\x7F]/g, ' ').trim();
  let match: RegExpMatchArray | null;

  switch (brand) {
    case 'TRUTEST':
      // New firmware:  RW,0342.7,KG  or  WI,342.7,KG  (comma or space separator)
      // Old firmware:  RW0342.7KG                       (no separator, leading zero-padded)
      match =
        s.match(/(?:RW|WI)[,\s]+0*(\d+\.?\d*)[,\s]+KG/i) ??
        s.match(/(?:RW|WI)0*(\d{2,4}\.?\d*)\s*KG/i);
      break;

    case 'GALLAGHER':
      // $W,342.7,kg  or  $W 342.7 KG
      match = s.match(/\$W[,\s]+(\d+\.?\d*)[,\s]+KG?/i);
      break;

    case 'COIMMA':
      // WT:342.7KG  or  WT: 342.7 KG  or  bare numeric
      match = s.match(/WT[:\s]+(\d+\.?\d*)\s*KG?/i) ?? s.match(/^(\d{2,4}\.?\d*)$/);
      break;

    case 'DIGISTAR':
      // P:342.7  or  bare numeric
      match = s.match(/P[:\s]+(\d+\.?\d*)/i) ?? s.match(/^(\d{2,4}\.?\d*)$/);
      break;

    default:
      // Fallback: any 2-4 digit number with optional decimal
      match = s.match(/\b(\d{2,4}\.?\d*)\b/);
  }

  if (match?.[1]) {
    const peso = parseFloat(match[1]);
    // Sanity range: 5 kg (neonato) → 1500 kg (touro adulto)
    if (peso >= 5 && peso <= 1500) {
      return Math.round(peso * 10) / 10;
    }
  }
  return null;
}

// ─── Helpers ──────────────────────────────────────────────────────────────────

function ts(): string {
  return new Date().toLocaleTimeString('pt-BR', { hour12: false });
}

// Pacotes BLE/serial chegam fragmentados (MTU ≈ 20 bytes). Este buffer acumula pedaços
// e só chama o callback quando uma linha completa se forma. Aceita \r\n, \n e \r isolado
// como terminador (várias balanças terminam só com \r; antes tudo ficava retido).
export function makeLineBuffer(onLine: (line: string) => void): (chunk: string) => void {
  let buf = '';
  return (chunk: string) => {
    buf += chunk;
    const lines = buf.split(/\r\n|\r|\n/);
    buf = lines.pop() ?? ''; // guarda o último fragmento incompleto
    for (const line of lines) {
      if (line.trim()) {
        onLine(line);
      }
    }
    // Proteção: protocolo sem terminador — processa o que houver e limpa.
    if (buf.length > 256) {
      if (buf.trim()) {
        onLine(buf);
      }
      buf = '';
    }
  };
}

// ─── Detector de estabilidade ─────────────────────────────────────────────────
//
// Balança de tronco transmite sem parar enquanto o animal se mexe; gravar a primeira
// leitura grava peso errado. O detector só declara "estável" após N leituras
// consecutivas dentro da tolerância, e só declara de novo quando o peso se afasta
// do último estável (entrou outro animal) — o mesmo animal não é lançado duas vezes.

export const STABLE_READINGS = 3;
export const STABLE_TOLERANCE_KG = 0.2;
export const STABLE_REARM_KG = 2;

export function createStabilityDetector(
  readings = STABLE_READINGS,
  tolerance = STABLE_TOLERANCE_KG,
  rearm = STABLE_REARM_KG
) {
  let win: number[] = [];
  let lastStable: number | null = null;
  return {
    /** Devolve o peso estável (uma única vez por animal) ou null. */
    push(peso: number): number | null {
      if (lastStable !== null && Math.abs(peso - lastStable) > rearm) {
        lastStable = null; // outro animal / mudança grande: rearma
      }
      win.push(peso);
      if (win.length > readings) {
        win.shift();
      }
      if (lastStable !== null || win.length < readings) {
        return null;
      }
      if (Math.max(...win) - Math.min(...win) > tolerance) {
        return null;
      }
      lastStable = win[win.length - 1];
      return lastStable;
    },
    reset() {
      win = [];
      lastStable = null;
    },
  };
}

// ─── Reducer ─────────────────────────────────────────────────────────────────

const initialState: ScaleState = {
  status: 'IDLE',
  brand: (localStorage.getItem('tauze_scale_brand') as ScaleBrand) || 'TRUTEST',
  connectionType: (localStorage.getItem('tauze_scale_type') as ScaleConnectionType) || 'BLUETOOTH',
  deviceName: null,
  currentWeight: null,
  stableWeight: null,
  stableSeq: 0,
  rawLog: [],
  errorMessage: null,
};

function reducer(state: ScaleState, action: ScaleAction): ScaleState {
  switch (action.type) {
    case 'SET_STATUS':
      return { ...state, status: action.payload, errorMessage: null };
    case 'SET_BRAND':
      return { ...state, brand: action.payload };
    case 'SET_CONNECTION_TYPE':
      return { ...state, connectionType: action.payload };
    case 'SET_DEVICE_NAME':
      return { ...state, deviceName: action.payload };
    case 'EMIT_WEIGHT':
      // A balança repete a mesma leitura várias vezes por segundo: sem mudança, não re-renderiza o app.
      return state.currentWeight === action.payload
        ? state
        : { ...state, currentWeight: action.payload };
    case 'EMIT_STABLE':
      return { ...state, stableWeight: action.payload, stableSeq: state.stableSeq + 1 };
    case 'ADD_LOG': {
      const last = state.rawLog[state.rawLog.length - 1];
      // ignora linha idêntica consecutiva (desconsiderando o horário)
      if (last && last.replace(/^\[[^\]]*\] /, '') === action.payload) {
        return state;
      }
      const log = [...state.rawLog, `[${ts()}] ${action.payload}`];
      return { ...state, rawLog: log.slice(-50) };
    }
    case 'SET_ERROR':
      // erro: dispositivo inutilizável — não mostrar nome "pareado" com ✓
      return { ...state, status: 'ERROR', errorMessage: action.payload, deviceName: null };
    case 'DISCONNECT':
      return {
        ...state,
        status: 'IDLE',
        deviceName: null,
        currentWeight: null,
        stableWeight: null,
        rawLog: [],
        errorMessage: null,
      };
    default:
      return state;
  }
}

// ─── Context ──────────────────────────────────────────────────────────────────

export interface ScaleContextValue {
  state: ScaleState;
  setBrand: (brand: ScaleBrand) => void;
  setConnectionType: (type: ScaleConnectionType) => void;
  connectBluetooth: () => Promise<void>;
  connectSerial: (baudRate: number) => Promise<void>;
  disconnect: () => void;
}

const ScaleContext = createContext<ScaleContextValue | null>(null);

// ─── Provider ─────────────────────────────────────────────────────────────────

export function ScaleProvider({ children }: { children: React.ReactNode }) {
  const [state, dispatch] = useReducer(reducer, initialState);

  // Refs hold active hardware references across renders
  const btDeviceRef = useRef<BluetoothDevice | null>(null);
  const btCharRef = useRef<BluetoothRemoteGATTCharacteristic | null>(null);
  const btRxHandlerRef = useRef<((ev: Event) => void) | null>(null);
  const btLostHandlerRef = useRef<(() => void) | null>(null);
  const serialPortRef = useRef<SerialPort | null>(null);
  const serialReaderRef = useRef<ReadableStreamDefaultReader<string> | null>(null);
  const serialPipeRef = useRef<Promise<void> | null>(null);
  // true enquanto o usuário está desconectando de propósito: impede a reconexão automática
  const manualRef = useRef(false);
  const stabilityRef = useRef(createStabilityDetector());

  // ── Setters ───────────────────────────────────────────────────────────────

  const setBrand = useCallback((brand: ScaleBrand) => {
    dispatch({ type: 'SET_BRAND', payload: brand });
    localStorage.setItem('tauze_scale_brand', brand);
  }, []);

  const setConnectionType = useCallback((type: ScaleConnectionType) => {
    dispatch({ type: 'SET_CONNECTION_TYPE', payload: type });
    localStorage.setItem('tauze_scale_type', type);
  }, []);

  // ── Raw data handler (shared by BT and Serial) ────────────────────────────

  const handleRawData = useCallback((raw: string, brand: ScaleBrand) => {
    const clean = raw.replace(/[\r\n]/g, '↵').trim();
    if (!clean) {
      return;
    }
    dispatch({ type: 'ADD_LOG', payload: `RAW » ${clean}` });
    const peso = parseWeightString(raw, brand);
    if (peso !== null) {
      dispatch({ type: 'EMIT_WEIGHT', payload: peso });
      const estavel = stabilityRef.current.push(peso);
      if (estavel !== null) {
        dispatch({ type: 'EMIT_STABLE', payload: estavel });
        dispatch({ type: 'ADD_LOG', payload: `✓ PESO ESTÁVEL: ${estavel} kg` });
      }
    }
  }, []);

  // ── GATT service discovery helper ─────────────────────────────────────────
  // Tries Nordic UART first (Tru-Test, most BLE scales), then Gallagher FFE0.
  // Both services are declared in optionalServices for all brands, so Chrome
  // will not throw SecurityError on either attempt.

  const discoverRxCharacteristic = async (
    server: BluetoothRemoteGATTServer,
    dispatchLog: (msg: string) => void
  ): Promise<BluetoothRemoteGATTCharacteristic> => {
    try {
      const svc = await server.getPrimaryService(NORDIC_UART_SERVICE);
      const char = await svc.getCharacteristic(NORDIC_UART_RX_CHAR);
      dispatchLog('Serviço Nordic UART (NUS) detectado.');
      return char;
    } catch {
      // Nordic UART not available — try Gallagher FFE0
    }

    try {
      const svc = await server.getPrimaryService(GALLAGHER_SERVICE);
      const char = await svc.getCharacteristic(GALLAGHER_CHAR);
      dispatchLog('Serviço Gallagher FFE0 detectado.');
      return char;
    } catch {
      // Neither found
    }

    throw new Error(
      'Nenhum serviço de balança reconhecido encontrado no dispositivo. ' +
        'Verifique se a balança está no modo de transmissão.'
    );
  };

  // ── BLE: liga o ouvinte de dados numa característica ──────────────────────
  // Usado na conexão inicial E na reconexão (a característica é um objeto novo
  // depois de reconectar; sem religar o ouvinte, a tela dizia "reconectado" mas
  // nenhum peso chegava mais).
  //
  // BLE MTU é 20–247 bytes: a linha de peso pode vir quebrada em várias notificações,
  // então bufferizamos até o terminador. latin1 para firmware antigo que manda bytes 0x80–0xFF.

  const attachBleRx = useCallback(
    async (rxChar: BluetoothRemoteGATTCharacteristic, brand: ScaleBrand) => {
      const prev = btCharRef.current;
      if (prev && btRxHandlerRef.current) {
        prev.removeEventListener('characteristicvaluechanged', btRxHandlerRef.current);
      }
      const decoder = new TextDecoder('latin1');
      const pushChunk = makeLineBuffer((line) => handleRawData(line, brand));
      const handler = (event: Event) => {
        const target = event.target as BluetoothRemoteGATTCharacteristic;
        if (target.value) {
          pushChunk(decoder.decode(target.value, { stream: true }));
        }
      };
      btRxHandlerRef.current = handler;
      rxChar.addEventListener('characteristicvaluechanged', handler);
      btCharRef.current = rxChar; // antes do await: releaseBluetooth() remove o ouvinte se falhar
      await rxChar.startNotifications();
    },
    [handleRawData]
  );

  /** Solta o GATT e os ouvintes do dispositivo BLE atual (sem mexer no estado da tela). */
  const releaseBluetooth = useCallback(() => {
    const device = btDeviceRef.current;
    if (device && btLostHandlerRef.current) {
      device.removeEventListener('gattserverdisconnected', btLostHandlerRef.current);
    }
    btLostHandlerRef.current = null;
    if (btCharRef.current && btRxHandlerRef.current) {
      btCharRef.current.removeEventListener('characteristicvaluechanged', btRxHandlerRef.current);
    }
    btRxHandlerRef.current = null;
    btCharRef.current = null;
    if (device?.gatt?.connected) {
      try {
        device.gatt.disconnect();
      } catch {
        /* ignora falha ao desconectar GATT */
      }
    }
    btDeviceRef.current = null;
  }, []);

  // ── Bluetooth connection ──────────────────────────────────────────────────

  const connectBluetooth = useCallback(async () => {
    if (!('bluetooth' in navigator)) {
      toast.error('Web Bluetooth não suportado. Use Chrome ou Edge no desktop.');
      return;
    }

    const { brand } = state;
    manualRef.current = false;
    stabilityRef.current.reset();

    try {
      dispatch({ type: 'SET_STATUS', payload: 'CONNECTING' });
      dispatch({ type: 'ADD_LOG', payload: 'Abrindo seletor de dispositivos Bluetooth...' });

      const nav = navigator as any;
      const device: BluetoothDevice = await nav.bluetooth.requestDevice(BRAND_BT_OPTIONS[brand]);

      dispatch({ type: 'SET_DEVICE_NAME', payload: device.name ?? 'Dispositivo BT' });
      dispatch({ type: 'ADD_LOG', payload: `Dispositivo: ${device.name ?? 'sem nome'}` });
      dispatch({ type: 'ADD_LOG', payload: 'Conectando ao servidor GATT...' });

      btDeviceRef.current = device;

      // ── Reconexão automática ────────────────────────────────────────────────
      // 'gattserverdisconnected' dispara quando o sinal cai ou a balança desliga — e
      // TAMBÉM quando o próprio usuário desconecta. Nesse caso (manualRef) não pode
      // reconectar (antes a balança religava sozinha e ficava presa a esta aba).
      // Tenta até 3 vezes com espera crescente (balança fora de alcance leva segundos).
      const onLost = async () => {
        if (manualRef.current || btDeviceRef.current !== device) {
          return;
        }
        dispatch({ type: 'ADD_LOG', payload: 'Conexão perdida. Tentando reconectar...' });
        for (let tentativa = 1; tentativa <= 3; tentativa++) {
          if (manualRef.current || btDeviceRef.current !== device) {
            return;
          }
          try {
            const server = await device.gatt!.connect();
            if (manualRef.current || btDeviceRef.current !== device) {
              server.disconnect();
              return;
            }
            const rxChar = await discoverRxCharacteristic(server, (msg) =>
              dispatch({ type: 'ADD_LOG', payload: msg })
            );
            stabilityRef.current.reset();
            await attachBleRx(rxChar, brand);
            dispatch({ type: 'ADD_LOG', payload: '✓ Reconectado com sucesso.' });
            toast('Balança reconectada.', { icon: '🔄' });
            return;
          } catch {
            await new Promise<void>((resolve) => {
              setTimeout(resolve, 1500 * tentativa);
            });
          }
        }
        if (manualRef.current || btDeviceRef.current !== device) {
          return;
        }
        releaseBluetooth();
        dispatch({ type: 'DISCONNECT' });
        toast.error(`Balança ${device.name ?? ''} desconectada. Reconexão falhou.`);
      };
      btLostHandlerRef.current = onLost;
      device.addEventListener('gattserverdisconnected', onLost);

      const server = await device.gatt!.connect();
      dispatch({ type: 'ADD_LOG', payload: 'GATT conectado.' });

      const rxChar = await discoverRxCharacteristic(server, (msg) =>
        dispatch({ type: 'ADD_LOG', payload: msg })
      );
      await attachBleRx(rxChar, brand);

      dispatch({ type: 'SET_STATUS', payload: 'CONNECTED' });
      dispatch({ type: 'ADD_LOG', payload: '✓ LINK ESTABELECIDO — AGUARDANDO PESAGEM...' });
      toast.success(`Balança ${device.name ?? ''} conectada!`);

      localStorage.setItem('tauze_scale_brand', brand);
      localStorage.setItem('tauze_scale_type', 'BLUETOOTH');
    } catch (err: any) {
      // Falhou depois de escolher o dispositivo: solta o GATT (senão a balança, que só
      // aceita uma conexão, fica ocupada até desligar).
      releaseBluetooth();
      // User closed the device picker without selecting — not an error
      if (err.name === 'NotFoundError') {
        dispatch({ type: 'SET_STATUS', payload: 'IDLE' });
        return;
      }
      const msg = err.message ?? 'Erro desconhecido na conexão Bluetooth.';
      dispatch({ type: 'SET_ERROR', payload: msg });
      toast.error(`Erro Bluetooth: ${msg}`);
      dispatch({ type: 'ADD_LOG', payload: `ERRO: ${msg}` });
    }
  }, [state.brand, attachBleRx, releaseBluetooth]);

  // ── Serial connection ─────────────────────────────────────────────────────

  /** Fecha a porta serial na ordem certa (cancela leitor → espera o pipe → fecha a porta). */
  const releaseSerial = useCallback(async () => {
    const reader = serialReaderRef.current;
    serialReaderRef.current = null;
    if (reader) {
      try {
        await reader.cancel();
      } catch {
        /* ignora falha ao cancelar leitor */
      }
    }
    // port.close() falha enquanto o pipe ainda segura o stream: precisa esperar ele terminar,
    // senão a porta fica aberta e a próxima conexão dá "The port is already open".
    const pipe = serialPipeRef.current;
    serialPipeRef.current = null;
    if (pipe) {
      await pipe.catch(() => {});
    }
    const port = serialPortRef.current;
    serialPortRef.current = null;
    if (port) {
      try {
        await port.close();
      } catch {
        /* ignora falha ao fechar porta */
      }
    }
  }, []);

  const connectSerial = useCallback(
    async (baudRate: number) => {
      if (!('serial' in navigator)) {
        toast.error('Web Serial não suportado. Use Chrome ou Edge no desktop.');
        return;
      }

      const { brand } = state;
      manualRef.current = false;
      stabilityRef.current.reset();

      try {
        dispatch({ type: 'SET_STATUS', payload: 'CONNECTING' });
        dispatch({ type: 'ADD_LOG', payload: 'Abrindo seletor de porta serial...' });

        const nav = navigator as any;
        const port: SerialPort = await nav.serial.requestPort();
        await port.open({ baudRate, dataBits: 8, stopBits: 1, parity: 'none' });
        serialPortRef.current = port;

        const info = await port.getInfo();
        const vid =
          (info as any).usbVendorId?.toString(16).toUpperCase().padStart(4, '0') ?? '????';
        const pid =
          (info as any).usbProductId?.toString(16).toUpperCase().padStart(4, '0') ?? '????';
        const label = `USB Serial — VID:${vid} PID:${pid} @ ${baudRate} baud`;

        // Pipe through TextDecoderStream using latin1 for RS-232 compatibility
        const textDecoder = new TextDecoderStream('latin1');
        const pipe = port.readable!.pipeTo(textDecoder.writable);
        serialPipeRef.current = pipe;
        const reader = textDecoder.readable.getReader();
        serialReaderRef.current = reader;

        dispatch({ type: 'SET_DEVICE_NAME', payload: label });
        dispatch({ type: 'SET_STATUS', payload: 'CONNECTED' });
        dispatch({ type: 'ADD_LOG', payload: `✓ Porta aberta. ${label}` });
        dispatch({ type: 'ADD_LOG', payload: 'Aguardando dados da balança...' });
        toast.success(`Porta serial conectada a ${baudRate} baud.`);

        localStorage.setItem('tauze_scale_brand', brand);
        localStorage.setItem('tauze_scale_type', 'USB');

        const pushChunk = makeLineBuffer((line) => handleRawData(line, brand));
        try {
          while (true) {
            const { value, done } = await reader.read();
            if (done) {
              break;
            }
            pushChunk(value);
          }
        } catch {
          // Leitura abortada: cancelamento do usuário ou cabo removido (tratado abaixo)
        } finally {
          reader.releaseLock();
        }

        // Se o leitor ainda é o atual, ninguém chamou disconnect(): a porta caiu
        // (cabo solto / balança desligada). Antes a tela seguia "conectada" para sempre.
        if (serialReaderRef.current === reader) {
          serialReaderRef.current = null;
          await releaseSerial();
          dispatch({
            type: 'SET_ERROR',
            payload: 'A porta serial foi desconectada (cabo ou balança).',
          });
          dispatch({ type: 'ADD_LOG', payload: 'ERRO: porta serial desconectada.' });
          toast.error('Balança desconectada: verifique o cabo USB.');
        }
      } catch (err: any) {
        await releaseSerial();
        if (err.name === 'NotFoundError') {
          dispatch({ type: 'SET_STATUS', payload: 'IDLE' });
          return;
        }
        const msg = err.message ?? 'Erro desconhecido na conexão serial.';
        dispatch({ type: 'SET_ERROR', payload: msg });
        toast.error(`Erro Serial: ${msg}`);
        dispatch({ type: 'ADD_LOG', payload: `ERRO: ${msg}` });
      }
    },
    [state.brand, handleRawData, releaseSerial]
  );

  // ── Disconnect ────────────────────────────────────────────────────────────

  const disconnect = useCallback(async () => {
    manualRef.current = true; // impede a reconexão automática do BLE
    const btChar = btCharRef.current;
    if (btChar) {
      try {
        await btChar.stopNotifications();
      } catch {
        /* ignora falha ao parar notificações */
      }
    }
    releaseBluetooth();
    await releaseSerial();
    stabilityRef.current.reset();
    // Marca e modelo escolhidos continuam salvos: são preferência do usuário, não da sessão.
    dispatch({ type: 'DISCONNECT' });
    toast('Balança desconectada.', { icon: '🔌' });
  }, [releaseBluetooth, releaseSerial]);

  // ── Cleanup on provider unmount ───────────────────────────────────────────

  useEffect(() => {
    return () => {
      manualRef.current = true;
      releaseBluetooth();
      void releaseSerial();
    };
  }, [releaseBluetooth, releaseSerial]);

  return (
    <ScaleContext.Provider
      value={{ state, setBrand, setConnectionType, connectBluetooth, connectSerial, disconnect }}
    >
      {children}
    </ScaleContext.Provider>
  );
}

// ─── Hook ─────────────────────────────────────────────────────────────────────

export function useScale(): ScaleContextValue {
  const ctx = useContext(ScaleContext);
  if (!ctx) {
    throw new Error('useScale must be used inside <ScaleProvider>');
  }
  return ctx;
}
