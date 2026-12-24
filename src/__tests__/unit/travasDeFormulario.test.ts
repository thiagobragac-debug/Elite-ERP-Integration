import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import { arquivosDoCodigo } from '../arquivosDoCodigo';

/**
 * Travas do Lote 6: reprovam o código quando um erro já corrigido tenta voltar por outra tela.
 * Os números são o que ainda falta migrar. Só podem DIMINUIR: ao migrar um campo, baixe o número.
 */
const arquivos = arquivosDoCodigo('src', /\.tsx$/);
const contar = (padrao: RegExp) =>
  arquivos.reduce((n, a) => n + (readFileSync(a, 'utf8').match(padrao)?.length ?? 0), 0);

describe('travas de formulário', () => {
  it('campo numérico novo usa CampoNumero ou CampoMoeda, não type="number"', () => {
    expect(contar(/type="number"/g)).toBeLessThanOrEqual(305);
  });

  it('campo de data novo usa DateInput, não o type="date" do navegador', () => {
    // DateInput recebe type="date" por costume em várias telas; aqui conta só o <input> cru.
    expect(contar(/<input\b[^>]*?type="date"/g)).toBeLessThanOrEqual(130);
  });

  it('os formulários já migrados continuam sem type="number" ', () => {
    for (const nome of ['WeightForm', 'FuelForm', 'LotForm']) {
      expect(readFileSync(`src/components/Forms/${nome}.tsx`, 'utf8')).not.toContain(
        'type="number"'
      );
    }
    // Lote 9: medidor e dinheiro da oficina e do tanque ("8.000" virava 8)
    for (const nome of [
      'components/Forms/MaintenanceForm',
      'pages/Fleet/components/OSClosingPanel',
      'pages/Fleet/components/PlanItemForm',
      'pages/Fleet/components/PumpClosing',
      'pages/Fleet/components/TireEventPanel',
      'pages/Fleet/components/Tires',
    ]) {
      expect(readFileSync(`src/${nome}.tsx`, 'utf8')).not.toContain('type="number"');
    }
  });

  it('número de texto livre é lido por numeroBr, não por replace da vírgula', () => {
    // "5.000" virava 5. O que resta é percentual ou campo type="number", que já entrega "1500.5".
    const todos = arquivosDoCodigo('src');
    const n = todos.reduce(
      (t, a) =>
        t +
        (readFileSync(a, 'utf8').match(/(Number|parseFloat)\([^;\n]{0,60}replace\(',', ?'\.'\)/g)
          ?.length ?? 0),
      0
    );
    expect(n).toBeLessThanOrEqual(56);
  });

  it('página sem fazenda explica o motivo, em vez de ficar em branco', () => {
    const paginas = arquivosDoCodigo('src/pages', /\.tsx$/).filter(
      (a) => !a.includes('/components/')
    );
    const emBranco = paginas.filter((a) =>
      /if \(!(activeTenantId|activeFarmId|activeFarm|tenant)\) \{\s*return null;/.test(
        readFileSync(a, 'utf8')
      )
    );
    expect(emBranco).toEqual([]);
  });

  it('nenhuma tela monta o próprio campo de seleção com id fixo', () => {
    // Dois campos abertos com o mesmo id faziam o clique valer na lista errada.
    expect(contar(/id="(async-)?searchable-select-portal"/g)).toBe(0);
  });
});
