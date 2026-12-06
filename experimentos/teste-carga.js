import http from 'k6/http';
import { check, sleep } from 'k6';

const BASE_URL    = __ENV.TARGET_URL;
const WORKLOAD    = __ENV.WORKLOAD || 'cpu-bound';
const OUT_DIR     = __ENV.OUT_DIR || '.';

// Parametros ajustaveis por variavel de ambiente
const PRIME_LIMIT = __ENV.PRIME_LIMIT || '100000';
const IO_BYTES    = parseInt(__ENV.IO_BYTES || '16384', 10); // 16 KB por operacao
const IMAGE_PATH  = __ENV.IMAGE_PATH || './imagem-teste.png';

// Carrega o binario apenas quando o workload for memory-bound
const IMAGE_BIN  = WORKLOAD === 'memory-bound' ? open(IMAGE_PATH, 'b') : null;
const IO_PAYLOAD = 'X'.repeat(IO_BYTES);

const PROFILES = {
  'cpu-bound':    { warm: 8,  peak: 35,  cool: 4,  pause: 0.10 },
  'memory-bound': { warm: 4,  peak: 20,  cool: 2,  pause: 0.25 },
  'io-bound':     { warm: 15, peak: 80,  cool: 8,  pause: 0.05 },
};

const cfg = PROFILES[WORKLOAD] || PROFILES['cpu-bound'];

export const options = {
  stages: [
    { duration: '1m', target: cfg.warm },
    { duration: '9m', target: cfg.warm },

    { duration: '1m', target: cfg.peak },
    { duration: '5m', target: cfg.peak },

    { duration: '1m', target: cfg.cool },
    { duration: '5m', target: cfg.cool },
  ],
  thresholds: {
    http_req_failed: ['rate<0.15'],
  },
};

export default function () {
  if (WORKLOAD === 'cpu-bound') {
    const res = http.get(`${BASE_URL}/api/primes?limit=${PRIME_LIMIT}`, {
      timeout: '15s',
    });
    check(res, {
      'cpu: status 200': (r) => r.status === 200,
    });

  } else if (WORKLOAD === 'io-bound') {
    const jsonHeaders = { headers: { 'Content-Type': 'application/json' }, timeout: '10s' };

    // 1. Escrita (POST /files -> 201 Created)
    const createRes = http.post(
      `${BASE_URL}/files`,
      JSON.stringify({ content: IO_PAYLOAD }),
      jsonHeaders
    );
    const created = check(createRes, {
      'io: POST /files 201': (r) => r.status === 201,
    });

    if (created) {
      const id = createRes.json('id');
      if (id) {
        // 2. Atualizacao/Append (PATCH /files/{id} -> 204 No Content)
        const patchRes = http.patch(
          `${BASE_URL}/files/${id}`,
          JSON.stringify({ content: IO_PAYLOAD }),
          jsonHeaders
        );
        check(patchRes, {
          'io: PATCH /files/{id} 204': (r) => r.status === 204,
        });

        // 3. Leitura (GET /files/{id} -> 200 OK)
        const getRes = http.get(`${BASE_URL}/files/${id}`, { timeout: '10s' });
        check(getRes, {
          'io: GET /files/{id} 200': (r) => r.status === 200,
        });
      }
    }

  } else if (WORKLOAD === 'memory-bound') {
    // Alterna entre CINZA e INVERTER conforme o numero da iteracao
    const operacao = (__ITER % 2 === 0) ? 'CINZA' : 'INVERTER';
    const formData = {
      file: http.file(IMAGE_BIN, 'imagem-teste.png', 'image/png'),
    };

    const res = http.post(
      `${BASE_URL}/api/imagens/processar?operacao=${operacao}`,
      formData,
      { timeout: '15s' }
    );
    check(res, {
      'mem: status 200': (r) => r.status === 200,
    });
  }

  sleep(cfg.pause);
}

export function handleSummary(data) {
  return {
    [`${OUT_DIR}/resumo-k6.json`]: JSON.stringify(data, null, 2),
  };
}
