"""Known errors of the (3, 0.4, 1) m profile, on individual inputs of test_gpu.py.

Each entry gives a sample number, a fingerprint of its inputs (not the result), and the
measured errors in the order of the check. Zero means no exception. The extra digits
keep the baseline precise enough to round changes to 1 µm or 1 µrad. Integer counts
are exact. Accuracy always uses the same limits as on the other profiles.
"""
import hashlib

import numpy as np


PROFILE = (3.0, 0.4, 1.0)

# The offending ball of #118 (1e5ff10, profile seed [2, 3], vertex 94). The order of
# the suites changed since then. Keep its centre, tangent direction and radius explicitly.
BALL = (3.428615764710567, 0.9477260296293277, 0.5939021180375195, 0.3192930524211547,
        0.3288246794684819, 0.9306303580797141, -0.1606283499039731, 0.3945519662620612)


# Fixed rays on both sides of the critical impact. The first reproduces #145.
# The next two used to turn spuriously in the ODE reference. The last body
# also checks the second image (turn > pi).
# Eye l, body l, reach, eye normal, tangent, body normal, (launch, distance) pairs.
RAYS = (
    (0.22087211906909943, -0.15332528187346206, 0.4,
     (-0.7809614388848289, 0.4630638243332889, 0.41913139415792583),
     (-0.13475653390552683, 0.5303329266311191, -0.8370111489703352),
     (-0.7599817185889642, -0.6364672347951944, 0.13167097798195032),
     ((1.8720258096641518, 3.1754701854636127),)),
    (25.015653610229492, 0.04567298195788777, 0.18000000000000002,
     (0.4720308430032978, 0.28663985120985824, -0.8336812813971455),
     (-0.7580288770154522, 0.6147727444937752, -0.21782262104355432),
     (0.14596402658880903, 0.2807830737736157, 0.9486070674542868),
     ((3.0274185713995703, 28.668034726829664),)),
    (5.923484802246094, -0.45724155928317933, 0.54,
     (-0.22339246537309448, -0.6905477225023529, 0.687924159599984),
     (-0.6483861653538183, -0.42169255125495614, -0.633853904929091),
     (-0.7289710887930495, -0.18603415912361118, 0.6587810283721343),
     ((2.7779232136625933, 9.596364912456398),
      (2.7779232136625933, 9.66170125026028),)),
    (25.031030654907227, 24.254160870065494, 0.25,
     (-0.3569086713451544, -0.36700326785969156, 0.8590254953719034),
     (-0.9017944472544203, 0.37525742780645066, -0.21435633365305826),
     (-0.015315689293289702, 0.5741597793978522, 0.8186000106176893),
     ((3.0274804293544313, 56.43795441652329),
      (3.027426609535499, 56.1132354200118),
      (3.027426609535499, 56.55467821859457),
      (3.027426609535499, 56.43906224753717),)),
)

def matches(space):
    return (space.rho0, space.h, space.R) == PROFILE


def fingerprint(row):
    """Use the shader's input precision. A changed sample must not inherit another's exception."""
    return hashlib.blake2s(np.asarray(row, '<f4').tobytes(), digest_size=8).hexdigest()


# #118. Projected ball: chord and surface distance (m).
PROJECTION = {
    0: ('1db942875ce5e398', 0.000057623, 0),
    17: ('1106bf1ca23ead3c', 0.174195372, 0.030453843),
    32: ('847564ac24f36040', 0.065157732, 0.004676068),
    67: ('3703afb9e502e6c9', 0, 0.159836913),
    113: ('957934ee06d418b2', 0.276391637, 0.128584602),
    118: ('9e42514ad1578ca5', 0.213477231, 0.057575081),
    254: ('12b4ffb8d2f2e447', 3.754735734, 3.855224225),
    267: ('ddaf0e147f8195c9', 0, 0.106234351),
    304: ('fd3217726d9e142b', 8.964780761, 6.121830082),
    319: ('e3a6882411aa4c43', 0, 0.214088543),
    358: ('0be4ca5a178073bc', 0.164014299, 0.302116924),
    366: ('a6277cd39de7eea4', 0.103205252, 0.054653482),
    372: ('b9ddab944ef32f90', 0, 0.105677526),
    374: ('59f68d7eb1f6ab91', 0.178335252, 0.072738397),
}
