// Run before a deploy (`firebase.json`, functions.predeploy): refuses to
// deploy what must not go out as it stands.
//
// Today that is one thing. Every request to Wikipedia and Wikidata says
// who is asking (`USER_AGENT` in `wiki.js`), and Wikimedia's policy wants
// a name, a version and a contact there. A value that names nobody gets
// a twentieth of the requests, so it must not go out by oversight.

const {USER_AGENT, userAgentProblem} = require('./wiki');

/** Why this tree must not be deployed, one line each; empty when it may. */
function problems(agent = USER_AGENT) {
  const problem = userAgentProblem(agent);
  return problem ?
    [`wiki.js USER_AGENT does not follow Wikimedia's policy: ${problem}`] :
    [];
}

if (require.main === module) {
  const found = problems();
  for (const line of found) console.error(`not deploying: ${line}`);
  process.exit(found.length ? 1 : 0);
}

module.exports = {problems};
