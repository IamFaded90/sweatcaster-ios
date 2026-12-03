"""Opt-in handoff of a Windows case to an already paired iPhone."""

from fastapi import APIRouter, Body, Depends, Request, Response

from sweatcaster.arian_case_store import CaseError, CaseStore
from sweatcaster.dto import ApiError


def register_arian_cases(app, settings, authorize):
    store = CaseStore(settings.output_root)

    def paired(request: Request, response: Response):
        authorize(request, settings)
        response.headers["Cache-Control"] = "no-store"

    def run(method, *args, **kwargs):
        try:
            return method(*args, paired=True, **kwargs)
        except CaseError as exc:
            raise ApiError(exc.status, "NOT_FOUND" if exc.status == 404 else "INVALID_INPUT", str(exc)) from exc

    router = APIRouter(prefix="/api/modules/v1/arian-cases", dependencies=[Depends(paired)], include_in_schema=False)

    @router.get("")
    def cases():
        return run(store.listing)

    @router.get("/{key}")
    def detail(key: str):
        return run(store.detail, key)

    @router.get("/{key}/sources/{source_id}")
    def document(key: str, source_id: str):
        name, content = run(store.source, key, source_id, text_only=True)
        return {"name": name, "text": content}

    @router.put("/{key}/notes")
    def add_note(key: str, body: dict = Body(...)):
        return run(store.note, key, body.get("kind"), body.get("text"), body.get("requestId"))

    app.include_router(router)
