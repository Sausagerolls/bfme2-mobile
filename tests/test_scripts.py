import unittest

from bfmeport.scripts import join_strings


class JoinStrings(unittest.TestCase):
    def test_short_sums_are_left_alone(self):
        text = 'const A := ("x"\n\t+ "y")\n'
        self.assertEqual(join_strings(text), text)

    def test_long_sum_becomes_one_string(self):
        text = 'const A := (""\n' + "".join(f'\t+ "{i:03}="\n' for i in range(300)) + '\t)\nconst B := "z"\n'
        self.assertEqual(join_strings(text), 'const A := ("' + "".join(f"{i:03}=" for i in range(300)) + '"\n\t)\nconst B := "z"\n')


if __name__ == "__main__":
    unittest.main()
