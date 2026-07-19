"""Service A - health-reporting Flask microservice."""
import os
from flask import Flask, jsonify

app = Flask(__name__)
VERSION = os.getenv("APP_VERSION", "1.0.0")


@app.route("/")
def root():
    return jsonify({"service": "a", "status": "healthy", "version": VERSION})


@app.route("/healthz")
def healthz():
    """Liveness probe endpoint."""
    return jsonify({"status": "ok"}), 200


@app.route("/readyz")
def readyz():
    """Readiness probe endpoint."""
    return jsonify({"status": "ready"}), 200


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=int(os.getenv("PORT", "5000")))
