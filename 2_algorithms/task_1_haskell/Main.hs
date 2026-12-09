module Main where

import Data.List (group, intercalate, sort)
import Data.Maybe (listToMaybe)
import System.Environment (getArgs)
import System.Exit (exitFailure)
import System.IO (hPutStrLn, stderr)
import Text.Read (readMaybe)

-- All sums of any two previous elements, not only sums with the last one.
candidates :: Int -> [Int] -> [Int]
candidates target chain = reverse (map head (group (sort sums)))
  where
    current = last chain
    sums = [value | (index, a) <- zip [0..] chain,
                    b <- take (index + 1) chain,
                    let value = a + b, value > current, value <= target]

search :: Int -> Int -> [Int] -> Maybe [Int]
search target remaining chain
  | current == target = Just chain
  | remaining == 0 = Nothing
  | toInteger current * 2 ^ remaining < toInteger target = Nothing
  | otherwise = listToMaybe
      [answer | next <- candidates target chain,
                Just answer <- [search target (remaining - 1) (chain ++ [next])]]
  where current = last chain

lowerBound :: Int -> Int
lowerBound target = length (takeWhile (< target) (iterate (* 2) 1))

shortestChain :: Int -> [Int]
shortestChain target = head
  [chain | depth <- [lowerBound target .. target - 1],
           Just chain <- [search target depth [1]]]

showPlan :: [Int] -> IO ()
showPlan [] = return ()
showPlan (first:rest) = go [first] rest
  where
    go _ [] = return ()
    go previous (value:values) = do
      let (a,b) = head [(x,y) | x <- previous, y <- previous, x+y == value]
      putStrLn ("x^" ++ show value ++ " = x^" ++ show a ++ " * x^" ++ show b)
      go (previous ++ [value]) values

main :: IO ()
main = do
  args <- getArgs
  case args of
    ["--help"] -> putStrLn "Usage: addition_chain.exe <exponent 1..100>"
    [value] -> case readMaybe value :: Maybe Int of
      Just n | n >= 1 && n <= 100 -> do
        let chain = shortestChain n
        putStrLn ("Exponent: " ++ show n)
        putStrLn ("Chain: " ++ intercalate " " (map show chain))
        putStrLn ("Multiplications: " ++ show (length chain - 1))
        putStrLn "Plan:"
        showPlan chain
      _ -> invalid
    _ -> invalid
  where
    invalid = do
      hPutStrLn stderr "Error: provide one integer exponent from 1 to 100."
      exitFailure
