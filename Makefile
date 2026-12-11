.PHONY: install run test eval docker
install:
	pip install -r requirements.txt
run:
	uvicorn app.api:app --reload
test:
	pytest -q
eval:
	python -m eval.run_eval
docker:
	docker build -t agentic-analytics-copilot . && docker run -p 8000:8000 agentic-analytics-copilot
