import { Component } from 'react';

export default class ErrorBoundary extends Component {
  state = { error: null, errorInfo: null };

  static getDerivedStateFromError(error) {
    return { error };
  }

  componentDidCatch(error, errorInfo) {
    console.error('ErrorBoundary caught:', error, errorInfo);
    this.setState({ errorInfo });
  }

  reset = () => this.setState({ error: null, errorInfo: null });

  render() {
    const { children, fallback } = this.props;
    const { error, errorInfo } = this.state;

    if (error) {
      if (fallback) {
        return typeof fallback === 'function'
          ? fallback({ error, errorInfo, reset: this.reset })
          : fallback;
      }
      return (
        <div className="error-boundary" style={{ padding: '24px', textAlign: 'center', color: '#e2e2e9' }}>
          <h2>Something went wrong</h2>
          <pre style={{ color: '#ef4444', fontSize: '12px', textAlign: 'left', overflow: 'auto', maxHeight: '300px', background: '#1e2025', padding: '16px', borderRadius: '8px', margin: '16px 0' }}>
            {error.toString()}
            {errorInfo?.componentStack && `\n\n${errorInfo.componentStack}`}
          </pre>
          <button
            type="button"
            className="primary-action"
            onClick={this.reset}
            style={{ marginTop: '16px' }}
          >
            Try again
          </button>
        </div>
      );
    }

    return children;
  }
}