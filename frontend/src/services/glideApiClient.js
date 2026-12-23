import {
  cleanServerUrl,
  normalizeAssist,
  normalizeCodeHelp,
  normalizeConfirmationStage,
  normalizeDocumentUpload,
  normalizeHealth,
  normalizeTask,
} from '../utils/glideModels.js';

export class GlideApiException extends Error {
  constructor(message, { statusCode = null, isNetwork = false } = {}) {
    super(message);
    this.name = 'GlideApiException';
    this.statusCode = statusCode;
    this.isNetwork = isNetwork;
  }
}

export class GlideApiClient {
  constructor({ baseUrl, onSlowWake = null } = {}) {
    this.baseUrl = cleanServerUrl(baseUrl);
    this.onSlowWake = onSlowWake;
    this._serverWoken = false;
    this._lastWakeAnnouncement = 0;
  }

  setBaseUrl(url) {
    this.baseUrl = cleanServerUrl(url);
    this._serverWoken = false;
  }

  _uri(path) {
    return `${this.baseUrl}${path}`;
  }

  async _extractErrorMessage(response) {
    try {
      const parsed = await response.json();
      if (parsed && typeof parsed === 'object' && parsed.detail != null) {
        return String(parsed.detail);
      }
    } catch {
      // Fall through to generic status message.
    }
    return `Request failed with status ${response.status}.`;
  }

  async _runWithTimeout(action, { announceSlowWake = true } = {}) {
    const timeoutMs = this._serverWoken ? 45000 : 65000;
    const controller = new AbortController();
    let completed = false;
    let timedOut = false;

    const timeoutId = setTimeout(() => {
      timedOut = true;
      controller.abort();
    }, timeoutMs);

    let slowTimerId = null;
    if (announceSlowWake && typeof this.onSlowWake === 'function') {
      slowTimerId = setTimeout(() => {
        if (completed) return;
        const now = Date.now();
        if (now - this._lastWakeAnnouncement >= 20000) {
          this._lastWakeAnnouncement = now;
          this.onSlowWake();
        }
      }, 5000);
    }

    try {
      const response = await action(controller.signal);
      if (!response.ok) {
        const message = await this._extractErrorMessage(response);
        throw new GlideApiException(message, { statusCode: response.status });
      }
      this._serverWoken = true;
      const data = await response.json();
      if (!data || typeof data !== 'object' || Array.isArray(data)) {
        throw new GlideApiException('Unexpected response format from server.');
      }
      return data;
    } catch (err) {
      if (err instanceof GlideApiException) {
        throw err;
      }
      if (timedOut) {
        throw new GlideApiException(
          `The Glide server at ${this.baseUrl} took too long to respond.`,
          { isNetwork: true }
        );
      }
      throw new GlideApiException(
        `Could not reach the Glide backend at ${this.baseUrl}. Make sure the server is running.`,
        { isNetwork: true }
      );
    } finally {
      completed = true;
      clearTimeout(timeoutId);
      if (slowTimerId !== null) clearTimeout(slowTimerId);
    }
  }

  async checkHealth({ announceSlowWake = false } = {}) {
    const started = performance.now();
    const data = await this._runWithTimeout(
      (signal) => fetch(this._uri('/health'), { signal }),
      { announceSlowWake }
    );
    const latencyMs = Math.round(performance.now() - started);
    return normalizeHealth(data, latencyMs);
  }

  async fetchTasks({ announceSlowWake = false } = {}) {
    const data = await this._runWithTimeout(
      (signal) => fetch(this._uri('/tasks'), { signal }),
      { announceSlowWake }
    );
    const rawList = Array.isArray(data.tasks) ? data.tasks : [];
    return rawList.map(normalizeTask);
  }

  async createTask(title) {
    const data = await this._runWithTimeout((signal) =>
      fetch(this._uri('/tasks'), {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ title }),
        signal,
      })
    );
    const task = normalizeTask(data.task);
    const reply = String(data.reply ?? `Added task ${task.title}.`);
    return { task, reply };
  }

  async toggleTask(taskId) {
    const data = await this._runWithTimeout((signal) =>
      fetch(this._uri(`/tasks/${taskId}/toggle`), {
        method: 'POST',
        signal,
      })
    );
    const task = normalizeTask(data.task);
    const reply = String(data.reply ?? 'Task updated.');
    return { task, reply };
  }

  async requestDeleteTask(taskId) {
    const data = await this._runWithTimeout((signal) =>
      fetch(this._uri(`/tasks/${taskId}/request-delete`), {
        method: 'POST',
        signal,
      })
    );
    return normalizeConfirmationStage(data);
  }

  async requestClearCompleted() {
    const data = await this._runWithTimeout((signal) =>
      fetch(this._uri('/tasks/request-clear-completed'), {
        method: 'POST',
        signal,
      })
    );
    return normalizeConfirmationStage(data);
  }

  async resolvePendingAction(endpoint) {
    const normalized = endpoint === 'confirm' ? 'confirm' : 'cancel';
    const data = await this._runWithTimeout((signal) =>
      fetch(this._uri(`/${normalized}`), {
        method: 'POST',
        signal,
      })
    );
    return normalizeAssist(data);
  }

  async sendAssistQuery(text, { provider = 'auto', language = 'en-US' } = {}) {
    const data = await this._runWithTimeout((signal) =>
      fetch(this._uri('/assist'), {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ text, provider, language }),
        signal,
      })
    );
    return normalizeAssist(data);
  }

  async analyzeCode({ question, code, provider = 'auto', language = 'en-US' }) {
    const cleanedCode = typeof code === 'string' ? code.trim() : '';
    const data = await this._runWithTimeout((signal) =>
      fetch(this._uri('/code-help'), {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          question,
          code: cleanedCode.length === 0 ? null : cleanedCode,
          provider,
          language,
        }),
        signal,
      })
    );
    return normalizeCodeHelp(data);
  }

  async uploadDocument(file, { provider = 'auto', language = 'en-US' } = {}) {
    const formData = new FormData();
    formData.append('file', file, file.name);
    formData.append('provider', provider);
    formData.append('language', language);
    const data = await this._runWithTimeout((signal) =>
      fetch(this._uri('/document'), {
        method: 'POST',
        body: formData,
        signal,
      })
    );
    return normalizeDocumentUpload(data, file.name);
  }

  async clearDocument() {
    const data = await this._runWithTimeout((signal) =>
      fetch(this._uri('/document'), {
        method: 'DELETE',
        signal,
      })
    );
    return String(data.reply ?? 'Active document removed.');
  }

  async analyzeVision({ mode, file, language = 'en-US' }) {
    const formData = new FormData();
    formData.append('mode', mode);
    formData.append('language', language);
    formData.append('file', file, file.name || 'capture.jpg');
    const data = await this._runWithTimeout((signal) =>
      fetch(this._uri('/vision'), {
        method: 'POST',
        body: formData,
        signal,
      })
    );
    return String(data.reply ?? 'Done.');
  }
}
