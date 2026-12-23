import { afterEach, describe, expect, it } from 'vitest';
import { ligarRastreadores, rastreadoresLigados } from './rastreadores';

const limpar = () =>
  document
    .querySelectorAll('#ga-script, #ga-inline, #fb-pixel, #landing-chat-container')
    .forEach((e) => e.remove());

describe('rastreadores da landing (LAND-01)', () => {
  afterEach(limpar);

  it('sem nada configurado não injeta nada', () => {
    ligarRastreadores({
      landing_analytics_id: null,
      landing_pixel_id: '',
      landing_chat_script: null,
    });
    expect(rastreadoresLigados()).toBe(false);
  });

  it('injeta Analytics e Pixel uma vez só', () => {
    const cfg = { landing_analytics_id: 'G-TESTE', landing_pixel_id: '123' };
    ligarRastreadores(cfg);
    ligarRastreadores(cfg);
    expect(document.querySelectorAll('#ga-script')).toHaveLength(1);
    expect(document.querySelectorAll('#fb-pixel')).toHaveLength(1);
    expect(rastreadoresLigados()).toBe(true);
  });

  it('o chat colado como <script> solto entra como script executável', () => {
    ligarRastreadores({
      landing_chat_script:
        '<script data-chat="1" type="text/plain">chat()</script><div id="bolha"></div>',
    });
    const caixa = document.getElementById('landing-chat-container')!;
    expect(caixa.querySelector('script')?.getAttribute('data-chat')).toBe('1');
    expect(caixa.querySelector('script')?.innerHTML).toBe('chat()');
    expect(caixa.querySelector('#bolha')).not.toBeNull();
  });
});
