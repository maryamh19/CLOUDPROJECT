
from flask import Flask, render_template
import os

app = Flask(__name__)

# This will help us distinguish Blue and Green versions later
APP_VERSION = os.environ.get("APP_VERSION", "1.0")

@app.route("/")
def home():
    return render_template(
        "index.html",
        version=APP_VERSION
    )

@app.route("/health")
def health():
    return {
        "status": "healthy",
        "version": APP_VERSION
    }, 200

if __name__ == "__main__":
    app.run(host="0.0.0.0", port=5000, debug=False)
