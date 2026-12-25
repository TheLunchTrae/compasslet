"""Create or update the draft GitHub Release for an uploaded release candidate; never publish it."""
import json
import os
import re
import sys
from urllib.error import HTTPError, URLError
from urllib.parse import quote
from urllib.request import Request, urlopen


class ReleaseError(ValueError):
    """A fixed diagnostic safe to print; never carries response bodies or the token."""


class FailedRequest(ReleaseError):
    def __init__(self, status, method, path):
        super().__init__('GitHub returned HTTP ' + str(status) + ' for ' + method + ' ' + path.split('?')[0] + '.')
        self.status = status


def require(condition, message):
    if not condition:
        raise ReleaseError(message)


class GitHub:
    def __init__(self, api_url, repository, token):
        self.base = api_url.rstrip('/') + '/repos/' + repository
        self.token = token

    def request(self, method, path, body=None):
        data = None if body is None else json.dumps(body).encode('utf-8')
        request = Request(self.base + path, data=data, method=method, headers={
            'Accept': 'application/vnd.github+json',
            'Authorization': 'Bearer ' + self.token,
            'X-GitHub-Api-Version': '2022-11-28',
            'Content-Type': 'application/json'})
        try:
            with urlopen(request, timeout=30) as response:
                return json.loads(response.read() or b'null')
        except HTTPError as error:
            error.close()
            if error.code == 404 and method == 'GET':
                return None
            raise FailedRequest(error.code, method, path) from None
        except (URLError, TimeoutError, OSError):
            raise ReleaseError('Could not reach GitHub for ' + method + ' ' + path.split('?')[0] + '.') from None


def releases_for(github, tag):
    """Drafts aren't returned by releases/tags/{tag}, so search the full list."""
    found = []
    page = 1
    while True:
        batch = github.request('GET', '/releases?per_page=100&page=' + str(page))
        require(isinstance(batch, list), 'GitHub returned an unexpected release list.')
        found += [release for release in batch if release.get('tag_name') == tag]
        if len(batch) < 100:
            return found
        page += 1


def draft_release(github, version, build, sha, uploaded_now=True):
    """uploaded_now is False when only this job is re-run, reusing an earlier attempt's upload."""
    tag = 'v' + version
    matches = releases_for(github, tag)
    if any(not release.get('draft') for release in matches):
        print('::warning::' + tag + ' is already published, so its release was left unchanged.')
        return None
    if github.request('GET', '/git/ref/tags/' + quote(tag, safe='')) is not None:
        print('::warning::Tag ' + tag + ' already exists without a published release, so no draft was '
              'made; publishing one would use that tag, not this build.')
        return None
    if matches:
        current = re.search(r'\*\*Build:\*\* ((\d+)\.\d+) \([0-9a-f]+\)\s*\Z', matches[0].get('body') or '')
        if not uploaded_now and current and int(current.group(2)) > int(build.split('.')[0]):
            # Re-running only an older run's draft job must not move the draft back to that run's build.
            print('::warning::The ' + tag + ' draft already has newer build ' + current.group(1) +
                  ', so it was left unchanged.')
            return None
        if len(matches) > 1:
            print('::warning::' + str(len(matches)) + ' drafts are tagged ' + tag + '; only the newest was '
                  'updated, so remove the others.')
    latest = github.request('GET', '/releases/latest')
    notes_request = {'tag_name': tag, 'target_commitish': sha}
    if latest is not None:
        notes_request['previous_tag_name'] = latest['tag_name']
    notes = github.request('POST', '/releases/generate-notes', notes_request)
    require(isinstance(notes, dict) and isinstance(notes.get('body'), str),
            'GitHub returned unexpected release notes.')
    build_line = '**Build:** ' + build + ' (' + sha[:7] + ')'
    body = notes['body'].rstrip() + '\n\n' + build_line + '\n'
    fields = {'tag_name': tag, 'target_commitish': sha, 'name': tag, 'body': body, 'draft': True}
    try:
        if matches:
            release = github.request('PATCH', '/releases/' + str(matches[0]['id']), fields)
            action = 'Updated'
        else:
            release = github.request('POST', '/releases', fields)
            action = 'Created'
    except FailedRequest as error:
        if error.status not in (403, 404):
            raise
        raise ReleaseError(
            str(error) + " GitHub can refuse this workflow's token when the workflow files on main have changed "
            'since the uploaded commit. Edit the ' + tag + ' draft by hand, or create it: set its target to '
            'commit ' + sha + ' and end its notes with this line:\n' + build_line) from None
    require(isinstance(release, dict) and release.get('draft') is True,
            'GitHub did not keep the release as a draft.')
    print(action + ' draft release ' + tag + ' for build ' + build + ' at ' + sha + '.')
    return release


def main():
    try:
        env = os.environ
        version = env.get('RELEASE_MARKETING_VERSION', '')
        build = env.get('RELEASE_BUILD_NUMBER', '')
        sha = env.get('RELEASE_SOURCE_SHA', '')
        require(re.fullmatch(r'\d+(?:\.\d+){0,2}', version), 'RELEASE_MARKETING_VERSION is missing or invalid.')
        require(re.fullmatch(r'\d+\.\d+', build), 'RELEASE_BUILD_NUMBER is missing or invalid.')
        require(re.fullmatch(r'[0-9a-f]{40}', sha), 'RELEASE_SOURCE_SHA is missing or invalid.')
        require(re.fullmatch(r'[\w.-]+/[\w.-]+', env.get('GITHUB_REPOSITORY', '')),
                'GITHUB_REPOSITORY is missing or invalid.')
        require(env.get('GITHUB_TOKEN'), 'GITHUB_TOKEN is missing.')
        github = GitHub(env.get('GITHUB_API_URL', 'https://api.github.com'), env['GITHUB_REPOSITORY'],
                        env['GITHUB_TOKEN'])
        # The upload's build number is the run number and attempt that uploaded it.
        uploaded_now = build == env.get('GITHUB_RUN_NUMBER', '') + '.' + env.get('GITHUB_RUN_ATTEMPT', '')
        draft_release(github, version, build, sha, uploaded_now)
        return 0
    except ReleaseError as error:
        print('Release draft failed: ' + str(error), file=sys.stderr)
        return 1


if __name__ == '__main__':
    sys.exit(main())
